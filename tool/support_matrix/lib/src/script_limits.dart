/// Reads the limits a shell script declares in its block of limit lines.
library;

/// One limit line of a script's block: `: "${NAME:=N}"   # reason`, with the
/// name in group 1, the seconds in group 2 and the reason in group 3. The
/// lint that guards the scripts holds this same form.
final RegExp limitLinePattern = RegExp(
  r'^: "\$\{([A-Z][A-Z0-9_]*):=([0-9]+)\}"[ \t]+# (.+)$',
  multiLine: true,
);

/// The seconds the script in [text] declares for [name] in its block, or null
/// when no limit line of the block declares it.
int? scriptLimit(String text, String name) {
  for (final RegExpMatch line in limitLinePattern.allMatches(text)) {
    if (line.group(1) == name) {
      return int.parse(line.group(2)!);
    }
  }
  return null;
}
