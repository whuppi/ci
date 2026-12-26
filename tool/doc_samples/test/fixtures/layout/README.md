# Layout

```dart @example /test/doc_samples/readme.dart#wide
final jar = await pantry.take('plum jam');
final url = 'https://pantry.example/jars'; // no comment in the string
/* a block comment alone is no code */ // so this one follows none
// this comment line is longer than the eighty columns that a sample line has!!!!
```

- The indentation of a list is no part of the sample:

  ```dart @example /test/doc_samples/readme.dart#eighty
  // this comment line is as long as the eighty columns that a sample line can be!
  ```

<!-- sample: shown, a sketch is laid out too -->
```dart
pantry.open(); // first
```

```sh
pantry --help # another language is laid out as it likes, however long its lines may be
```
