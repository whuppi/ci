# Pantry

<!-- needs: another tool's comment is not this tool's -->

```yaml
dependencies:
  pantry: ^1.0.0
```

```dart @example /test/doc_samples/readme.dart#open
import 'package:pantry/pantry.dart';

final pantry = Pantry();
await pantry.open();
```

<details>
<summary>In a list</summary>

1. Put a jar on the shelf:

   ```dart @example /test/doc_samples/run/readme.dart#put
   await pantry.put('plum jam');
   ```

</details>

<!--
A comment holds what a reader does not see:

```
no language here
```
-->

~~~dart @example example/main.dart
import 'package:pantry/pantry.dart';

void main() => print(Pantry());
~~~

<!-- sample: shown, the server is not public -->
```dart
await server.start();
```
