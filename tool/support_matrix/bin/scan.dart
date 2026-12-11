/// Lists every call the code of some folders makes outside the package: the
/// browser's APIs through `package:web`, the names read through
/// `dart:js_interop_unsafe`, and the symbols looked up through `dart:ffi`.
///
/// `dart scan.dart FOLDER...` resolves every `.dart` file under the folders and
/// prints one line per distinct call, sorted. Exits 0, and 2 with a message
/// when a folder does not exist, a folder has no package configuration, a file
/// does not resolve, or an import, export or part directive does not resolve.
library;

import 'dart:io';

import 'package:analyzer/dart/analysis/analysis_context_collection.dart';
import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/diagnostic/diagnostic.dart';

/// Scans the folders named on the command line.
Future<void> main(List<String> args) async {
  if (args.isEmpty) {
    stderr.writeln('usage: scan.dart FOLDER...');
    exitCode = 2;
    return;
  }
  final List<String> folders = <String>[];
  for (final String arg in args) {
    final Directory dir = Directory(arg);
    if (!dir.existsSync()) {
      stderr.writeln('scan: no such folder: $arg');
      exitCode = 2;
      return;
    }
    folders.add(dir.resolveSymbolicLinksSync());
  }
  for (final String folder in folders) {
    if (_packageConfigOf(folder) == null) {
      stderr.writeln('scan: no $_packageConfig found for $folder or above it: '
          'run `dart pub get` (or `flutter pub get`) first');
      exitCode = 2;
      return;
    }
  }
  final AnalysisContextCollection collection =
      AnalysisContextCollection(includedPaths: folders);
  final Set<String> calls = <String>{};
  final List<String> unresolved = <String>[];
  try {
    for (final String folder in folders) {
      final List<String> files = <String>[
        for (final FileSystemEntity entity
            in Directory(folder).listSync(recursive: true))
          if (entity is File && entity.path.endsWith('.dart')) entity.path,
      ]..sort();
      for (final String path in files) {
        final SomeResolvedUnitResult result = await collection
            .contextFor(path)
            .currentSession
            .getResolvedUnit(path);
        if (result is! ResolvedUnitResult) {
          stderr.writeln('scan: cannot resolve $path');
          exitCode = 2;
          return;
        }
        unresolved.addAll(_unresolvedDirectives(result));
        result.unit.accept(_Finder(calls));
      }
    }
  } finally {
    await collection.dispose();
  }
  if (unresolved.isNotEmpty) {
    stderr.writeln(unresolved.join('\n'));
    exitCode = 2;
    return;
  }
  final List<String> sorted = calls.toList()..sort();
  for (final String call in sorted) {
    stdout.writeln(call);
  }
}

const String _packageConfig = '.dart_tool/package_config.json';

/// The package configuration the analyzer finds for [folder]: the nearest
/// `.dart_tool/package_config.json` in it or a folder above it, or null.
File? _packageConfigOf(String folder) {
  Directory at = Directory(folder);
  while (true) {
    final File file = File('${at.path}/$_packageConfig');
    if (file.existsSync()) {
      return file;
    }
    final Directory parent = at.parent;
    if (parent.path == at.path) {
      return null;
    }
    at = parent;
  }
}

/// One line, `<file>:<line>: cannot resolve '<uri>'`, for each import, export
/// or part directive of [result] that the analyzer reports as unresolvable.
List<String> _unresolvedDirectives(ResolvedUnitResult result) {
  const Set<String> codes = <String>{
    'uri_does_not_exist',
    'uri_has_not_been_generated',
  };
  return <String>[
    for (final Diagnostic diagnostic in result.diagnostics)
      if (codes.contains(diagnostic.diagnosticCode.lowerCaseName))
        '${result.path}:'
            '${result.lineInfo.getLocation(diagnostic.offset).lineNumber}: '
            "cannot resolve '${_unquoted(result.content.substring(diagnostic.offset, diagnostic.offset + diagnostic.length))}'",
  ];
}

/// [literal] without its quotes.
String _unquoted(String literal) =>
    literal.length >= 2 ? literal.substring(1, literal.length - 1) : literal;

/// Whether [element] is declared in a library of `package:web`.
bool _isWeb(Element? element) =>
    element?.library?.uri.toString().startsWith('package:web/') ?? false;

/// Whether [element] is declared in the library [uri].
bool _isIn(Element? element, String uri) =>
    element?.library?.uri.toString() == uri;

/// The nearest interface or extension type that declares [element].
InterfaceElement? _owner(Element? element) {
  Element? at = element is InterfaceElement ? element : element?.enclosingElement;
  while (at != null && at is! InterfaceElement) {
    at = at.enclosingElement;
  }
  return at as InterfaceElement?;
}

/// The name [element] is declared with.
String _declared(Element element) => element.displayName;

/// Collects the lines of the calls in one resolved unit.
class _Finder extends RecursiveAstVisitor<void> {
  /// Creates a finder that adds its lines to [calls].
  _Finder(this.calls);

  /// The distinct lines found so far.
  final Set<String> calls;

  @override
  void visitNamedType(NamedType node) {
    final Element? element = node.element;
    if (element is InterfaceElement && _isWeb(element)) {
      calls.add('web type ${_declared(element)}');
    }
    super.visitNamedType(node);
  }

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    final Element? element = node.element;
    if (_isWeb(element)) {
      if (element is InterfaceElement) {
        calls.add('web type ${_declared(element)}');
      } else if (element is ExecutableElement &&
          element is! ConstructorElement &&
          element is! SetterElement) {
        _member(element);
      } else if (element is FieldElement) {
        _member(element);
      }
    }
    super.visitSimpleIdentifier(node);
  }

  void _member(Element element) {
    final InterfaceElement? owner = _owner(element);
    if (owner == null) {
      return;
    }
    final bool isStatic = switch (element) {
      ExecutableElement(:final bool isStatic) => isStatic,
      FieldElement(:final bool isStatic) => isStatic,
      _ => false,
    };
    final String kind = isStatic ? 'static' : 'member';
    calls.add('web $kind ${_declared(owner)}.${_declared(element)}');
  }

  @override
  void visitAssignmentExpression(AssignmentExpression node) {
    final Element? element = node.writeElement;
    if (_isWeb(element) && element is! ConstructorElement) {
      final InterfaceElement? owner = _owner(element);
      if (owner != null) {
        calls.add('web setter ${_declared(owner)}.${_declared(element!)}');
      }
    }
    super.visitAssignmentExpression(node);
  }

  @override
  void visitInstanceCreationExpression(InstanceCreationExpression node) {
    final ConstructorElement? constructor = node.constructorName.element;
    if (_isWeb(constructor)) {
      final InterfaceElement? owner = _owner(constructor);
      if (owner != null) {
        calls.add('web construct ${_declared(owner)}');
        final String via = _via(node);
        for (final Argument argument in node.argumentList.arguments) {
          if (argument is NamedArgument) {
            final FormalParameterElement? parameter =
                argument.correspondingParameter;
            final String? name = parameter?.name;
            if (name != null) {
              calls.add('web argument ${_declared(owner)}.$name $via');
            }
          }
        }
      }
    }
    super.visitInstanceCreationExpression(node);
  }

  /// `<Owner>.<method>` when [node] is an argument of a call of a web method,
  /// else `-`.
  String _via(InstanceCreationExpression node) {
    final AstNode? list = node.parent;
    final AstNode? call = list is ArgumentList ? list.parent : null;
    if (call is MethodInvocation) {
      final Element? element = call.methodName.element;
      final InterfaceElement? owner = _owner(element);
      if (_isWeb(element) && owner != null) {
        return '${_declared(owner)}.${_declared(element!)}';
      }
    }
    return '-';
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    final Element? element = node.methodName.element;
    if (_isIn(element, 'dart:js_interop_unsafe')) {
      calls.add('web name ${_text(node.argumentList)}');
    } else if (_isIn(element, 'dart:ffi') &&
        (element!.displayName == 'lookup' ||
            element.displayName == 'lookupFunction')) {
      calls.add('native symbol ${_text(node.argumentList)}');
    }
    super.visitMethodInvocation(node);
  }

  /// The first argument of [list] when it is a string literal or such a
  /// literal's `.toJS`, else `?`.
  String _text(ArgumentList list) {
    if (list.arguments.isEmpty) {
      return '?';
    }
    Expression first = list.arguments.first.argumentExpression;
    if (first is PropertyAccess &&
        first.propertyName.name == 'toJS' &&
        first.target != null) {
      first = first.target!;
    }
    if (first is StringLiteral) {
      return first.stringValue ?? '?';
    }
    return '?';
  }
}
