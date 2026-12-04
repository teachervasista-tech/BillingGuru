import 'package:sqflite/sqflite.dart';

/// Next number in a series of document numbers sharing [prefix], e.g.
/// `KP2627-` → `KP2627-0007`. The counter is at least four digits and
/// grows past 9999.
Future<String> nextDocumentNumber(
  DatabaseExecutor db, {
  required String table,
  required String column,
  required String prefix,
}) async {
  final rows = await db.rawQuery(
    '''
    SELECT MAX(CAST(SUBSTR($column, ?) AS INTEGER)) AS last_sequence
    FROM $table
    WHERE $column LIKE ? ESCAPE '\\'
    ''',
    [prefix.length + 1, '${_escapeLike(prefix)}%'],
  );
  final last = (rows.first['last_sequence'] as int?) ?? 0;
  return '$prefix${(last + 1).toString().padLeft(4, '0')}';
}

String _escapeLike(String text) =>
    text.replaceAll(r'\', r'\').replaceAll('%', r'\%').replaceAll('_', r'\_');
