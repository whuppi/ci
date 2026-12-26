# Equal

A changed line:

```dart @example /test/doc_samples/readme.dart#copy
await pantry.copy('plum jam');
// done
```

A missing line:

```dart @example /test/doc_samples/readme.dart#copy
await pantry.copy('plum jam', to: 'cellar');
```

A line too many:

```dart @example /test/doc_samples/readme.dart#copy
await pantry.copy('plum jam', to: 'cellar');
// done
// really
```

An empty fence, in a list:

- Copy a jar:

  ```dart @example /test/doc_samples/readme.dart#copy
  ```

Equal:

```dart @example /test/doc_samples/readme.dart#copy
await pantry.copy('plum jam', to: 'cellar');
// done
```

A sample that would close its own fence, and one that does not:

```dart @example /test/doc_samples/fence.dart#fence
```

````dart @example /test/doc_samples/fence.dart#fence
const help = """
```
pantry --help
```
""";
````
