"""Judges the archive of take_results.sh, unpacks it into a new folder and places it.

Usage: take_results.py <archive.tar> <new folder> <workspace>
"""
import os
import sys
import tarfile

FILES = 20000


def refuse(text):
    print(f'::error::results: {text}; nothing was taken', file=sys.stderr)
    sys.exit(1)


def main(archive, new, workspace):
    limit = int(os.environ['CI_RESULTS_BYTES_LIMIT'])
    if os.path.getsize(archive) > limit:
        refuse(f'the archive is over {limit} bytes')
    members = []
    total = 0
    try:
        with tarfile.open(archive, 'r:') as opened:
            for member in opened:
                name = os.path.normpath(member.name)
                if name == '.':
                    continue
                if os.path.isabs(member.name) or name == '..' or name.startswith('..' + os.sep):
                    refuse(f'a member leaves the folder: {member.name!r}')
                if not (member.isreg() or member.isdir()):
                    refuse(f'a member that is no regular file and no folder: {member.name!r}')
                total += member.size
                if total > limit:
                    refuse(f'the files weigh over {limit} bytes')
                members.append((name, member))
                if len(members) > FILES:
                    refuse(f'over {FILES} members')

            os.makedirs(new)
            for name, member in members:
                path = os.path.join(new, name)
                if member.isdir():
                    os.makedirs(path, exist_ok=True)
                    continue
                os.makedirs(os.path.dirname(path), exist_ok=True)
                with opened.extractfile(member) as source, open(path, 'wb') as out:
                    out.write(source.read())
    except (tarfile.TarError, OSError, ValueError) as error:
        refuse(f'the archive cannot be read ({type(error).__name__}: {error})')

    results = os.path.join(workspace, 'test-results')
    # Every place that will be written is looked at before the first write.
    targets = [results] + [os.path.join(results, name) for name, _ in members]
    for target in targets:
        parts = os.path.relpath(target, workspace).split(os.sep)
        for end in range(1, len(parts) + 1):
            if os.path.islink(os.path.join(workspace, *parts[:end])):
                refuse(f'{os.path.join(*parts[:end])} is a link in the workspace')
    os.makedirs(results, exist_ok=True)
    for name, member in members:
        target = os.path.join(results, name)
        if member.isdir():
            os.makedirs(target, exist_ok=True)
            continue
        os.makedirs(os.path.dirname(target), exist_ok=True)
        flags = os.O_WRONLY | os.O_CREAT | os.O_TRUNC | os.O_NOFOLLOW
        with os.fdopen(os.open(target, flags, 0o644), 'wb') as out, open(os.path.join(new, name), 'rb') as source:
            out.write(source.read())


if __name__ == '__main__':
    main(*sys.argv[1:4])
