// Pulls a public Tart image from ghcr.io and writes its raw disk, many layers at once.
//
// The manifest is asked for by its digest and hashed against it. Each layer is hashed
// against the digest the manifest names while it arrives; a disk layer, Apple's LZ4
// frame, is unpacked in the same stream, hashed against the digest and size it carries,
// and written at its own place of the disk. Nothing waits on the disk packed, and blocks
// of zeros stay holes. A layer that fails is asked for again, four times at most.
//
// Usage: pull <repository> <sha256:manifest digest> <folder> <layers at once> <seconds per try>
package main

import (
	"bytes"
	"context"
	"crypto/sha256"
	"crypto/tls"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"hash"
	"io"
	"log"
	"net/http"
	"os"
	"path/filepath"
	"strconv"
	"sync"
	"sync/atomic"
	"time"

	"github.com/go-compressions/lz4"
)

const (
	registry = "https://ghcr.io"
	tart     = "application/vnd.cirruslabs.tart."
	note     = "org.cirruslabs.tart."
	block    = 64 * 1024
	tries    = 4
)

var (
	zeros    = make([]byte, block)
	received atomic.Int64
	// One connection per layer: over HTTP/2 all of them would share one.
	client = &http.Client{Transport: &http.Transport{
		Proxy:                 http.ProxyFromEnvironment,
		TLSNextProto:          map[string]func(string, *tls.Conn) http.RoundTripper{},
		MaxIdleConnsPerHost:   64,
		ResponseHeaderTimeout: time.Minute,
	}}
)

type layer struct {
	MediaType   string            `json:"mediaType"`
	Digest      string            `json:"digest"`
	Size        int64             `json:"size"`
	Annotations map[string]string `json:"annotations"`
	offset      int64
	plain       int64
}

// get opens a path of the repository with a fresh anonymous token, since a token ends
// after minutes and a pull lasts longer.
func get(ctx context.Context, repository, path, accept string) (io.ReadCloser, error) {
	ask := func(url string, headers map[string]string) (*http.Response, error) {
		request, err := http.NewRequestWithContext(ctx, http.MethodGet, url, nil)
		if err != nil {
			return nil, err
		}
		for name, value := range headers {
			request.Header.Set(name, value)
		}
		response, err := client.Do(request)
		if err != nil {
			return nil, err
		}
		if response.StatusCode != http.StatusOK {
			_ = response.Body.Close()
			return nil, fmt.Errorf("%s answered %s", request.URL.Host, response.Status)
		}
		return response, nil
	}
	answer, err := ask(registry+"/token?service=ghcr.io&scope=repository:"+repository+":pull", nil)
	if err != nil {
		return nil, err
	}
	var token struct {
		Token string `json:"token"`
	}
	err = json.NewDecoder(answer.Body).Decode(&token)
	_ = answer.Body.Close()
	if err != nil {
		return nil, err
	}
	headers := map[string]string{"Authorization": "Bearer " + token.Token}
	if accept != "" {
		headers["Accept"] = accept
	}
	response, err := ask(registry+"/v2/"+repository+path, headers)
	if err != nil {
		return nil, err
	}
	return response.Body, nil
}

func digest(h hash.Hash) string { return "sha256:" + hex.EncodeToString(h.Sum(nil)) }

// counter counts the bytes that arrive, for the speed.
type counter struct{}

func (counter) Write(data []byte) (int, error) {
	received.Add(int64(len(data)))
	return len(data), nil
}

// placeWriter writes at its own place of the disk. A second try writes zeros too, since
// the first may have left other bytes there.
type placeWriter struct {
	disk   *os.File
	offset int64
	all    bool
}

func (w *placeWriter) Write(data []byte) (int, error) {
	written := 0
	for written < len(data) {
		end := min(written+block, len(data))
		part := data[written:end]
		if w.all || !bytes.Equal(part, zeros[:len(part)]) {
			if _, err := w.disk.WriteAt(part, w.offset); err != nil {
				return written, err
			}
		}
		w.offset += int64(len(part))
		written = end
	}
	return written, nil
}

func take(repository string, item layer, disk *os.File, folder string, again bool, limit time.Duration) error {
	ctx, cancel := context.WithTimeout(context.Background(), limit)
	defer cancel()
	body, err := get(ctx, repository, "/blobs/"+item.Digest, "")
	if err != nil {
		return err
	}
	defer body.Close()
	packed := sha256.New()
	source := io.TeeReader(body, io.MultiWriter(packed, counter{}))

	if item.MediaType != tart+"disk.v2" {
		name := map[string]string{tart + "config.v1": "config.json", tart + "nvram.v1": "nvram.bin"}[item.MediaType]
		out, err := os.Create(filepath.Join(folder, name))
		if err != nil {
			return err
		}
		if _, err := io.Copy(out, source); err != nil {
			return err
		}
		if err := out.Close(); err != nil {
			return err
		}
	} else {
		plain := sha256.New()
		target := &placeWriter{disk: disk, offset: item.offset, all: again}
		size, err := lz4.DecompressAppleStream(io.MultiWriter(target, plain), source)
		if err != nil {
			return err
		}
		if int64(size) != item.plain {
			return fmt.Errorf("it unpacks to %d bytes, and the manifest says %d", size, item.plain)
		}
		if want := item.Annotations[note+"uncompressed-content-digest"]; digest(plain) != want {
			return fmt.Errorf("its unpacked bytes have the digest %s, and the manifest says %s", digest(plain), want)
		}
		// What follows the frame belongs to the layer's digest too.
		if _, err := io.Copy(io.Discard, source); err != nil {
			return err
		}
	}
	if got := digest(packed); got != item.Digest {
		return fmt.Errorf("its bytes have the digest %s", got)
	}
	return nil
}

func readManifest(repository, want string) ([]layer, int64) {
	ctx, cancel := context.WithTimeout(context.Background(), 2*time.Minute)
	defer cancel()
	body, err := get(ctx, repository, "/manifests/"+want, "application/vnd.oci.image.manifest.v1+json")
	if err != nil {
		log.Fatalf("the manifest did not come: %v", err)
	}
	defer body.Close()
	data, err := io.ReadAll(body)
	if err != nil {
		log.Fatalf("the manifest did not come: %v", err)
	}
	h := sha256.New()
	h.Write(data)
	if digest(h) != want {
		log.Fatalf("the registry's manifest has the digest %s, and %s is pinned", digest(h), want)
	}
	var manifest struct {
		Layers []layer `json:"layers"`
	}
	if err := json.Unmarshal(data, &manifest); err != nil {
		log.Fatal(err)
	}
	var end int64
	for i := range manifest.Layers {
		item := &manifest.Layers[i]
		switch item.MediaType {
		case tart + "config.v1", tart + "nvram.v1":
		case tart + "disk.v2":
			item.offset = end
			if item.plain, err = strconv.ParseInt(item.Annotations[note+"uncompressed-size"], 10, 64); err != nil {
				log.Fatal(err)
			}
			end += item.plain
		default:
			log.Fatalf("a layer has the type %s, which this program does not know", item.MediaType)
		}
	}
	if end == 0 {
		log.Fatal("the manifest names no disk layer")
	}
	return manifest.Layers, end
}

func main() {
	log.SetFlags(0)
	log.SetPrefix("::error::macos-vm: ")
	if len(os.Args) != 6 {
		log.Fatal("usage: pull <repository> <sha256:digest> <folder> <layers at once> <seconds per try>")
	}
	repository, folder := os.Args[1], os.Args[3]
	workers, err := strconv.Atoi(os.Args[4])
	if err != nil || workers < 1 {
		log.Fatalf("the layers at once must be a whole number, got %q", os.Args[4])
	}
	seconds, err := strconv.Atoi(os.Args[5])
	if err != nil {
		log.Fatal(err)
	}
	began := time.Now()
	layers, size := readManifest(repository, os.Args[2])
	disk, err := os.Create(filepath.Join(folder, "disk.img"))
	if err != nil {
		log.Fatal(err)
	}
	if err := disk.Truncate(size); err != nil {
		log.Fatal(err)
	}

	var finished atomic.Int64
	speed := func() string {
		spent := time.Since(began).Seconds()
		megabytes := float64(received.Load()) / 1e6
		return fmt.Sprintf("%.0f MB in %.0f s, %.0f MB per second", megabytes, spent, megabytes/spent)
	}
	go func() {
		for range time.Tick(15 * time.Second) {
			fmt.Printf("macos-vm: %d/%d layers, %s\n", finished.Load(), len(layers), speed())
		}
	}()

	work := make(chan layer)
	var group sync.WaitGroup
	for range workers {
		group.Add(1)
		go func() {
			defer group.Done()
			for item := range work {
				for try := 1; ; try++ {
					err := take(repository, item, disk, folder, try > 1, time.Duration(seconds)*time.Second)
					if err == nil {
						break
					}
					if try == tries {
						log.Fatalf("layer %s failed %d times: %v", item.Digest, tries, err)
					}
					fmt.Printf("macos-vm: try %d of layer %s failed: %v\n", try, item.Digest, err)
					time.Sleep(time.Duration(try) * 2 * time.Second)
				}
				finished.Add(1)
			}
		}()
	}
	for _, item := range layers {
		work <- item
	}
	close(work)
	group.Wait()
	if err := disk.Close(); err != nil {
		log.Fatal(err)
	}
	fmt.Printf("macos-vm: pulled all %d layers with %d at once: %s\n", len(layers), workers, speed())
}
