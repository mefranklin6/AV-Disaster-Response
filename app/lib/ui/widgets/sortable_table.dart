import 'package:collection/collection.dart';
import 'package:material_ui/material_ui.dart';

import 'announcer.dart';

/// One column of a [SortableTable].
@immutable
class TableColumnSpec<T> {
  /// Creates a column. Without [compare] the column cannot be sorted.
  const TableColumnSpec({
    required this.label,
    required this.cell,
    this.compare,
    this.numeric = false,
  });

  /// The header text.
  final String label;

  /// Builds the cell for one row. Use text, a [StatusChip] or a button;
  /// buttons should name their row ("Open SCI 101").
  final Widget Function(T row) cell;

  /// Orders two rows ascending by this column. Null for unsortable columns.
  final Comparator<T>? compare;

  /// Whether the column holds numbers, aligned right.
  final bool numeric;
}

/// A [DataTable] that the commander can sort by keyboard or pointer.
///
/// Each sortable header is a button: Tab reaches it, and Enter or Space
/// sorts by it, then reverses the order. The header reads "sorted
/// ascending" or "sorted descending" for the sorted column, and the new
/// order is announced (WCAG 2.1.1, 4.1.2, 4.1.3). Focus is drawn by the
/// app-wide focus ring. Rows grow with their text instead of clipping at
/// large text sizes, and the table scrolls sideways when it is wider than
/// the window. Sorting is stable, so equal rows keep their order.
class SortableTable<T> extends StatefulWidget {
  /// Creates the table.
  const SortableTable({
    super.key,
    required this.columns,
    required this.rows,
    this.initialSortColumn,
    this.initialAscending = true,
    this.rowKey,
  });

  /// The columns, left to right.
  final List<TableColumnSpec<T>> columns;

  /// The rows, in their unsorted order.
  final List<T> rows;

  /// The column sorted at first, or null to keep [rows] in order.
  final int? initialSortColumn;

  /// Whether the first sort is ascending.
  final bool initialAscending;

  /// A stable key for a row, so focus and state follow it when the order
  /// changes.
  final Object Function(T row)? rowKey;

  @override
  State<SortableTable<T>> createState() => _SortableTableState<T>();
}

class _SortableTableState<T> extends State<SortableTable<T>> {
  late int? _sortColumn = widget.initialSortColumn;
  late bool _ascending = widget.initialAscending;

  List<T> get _sorted {
    final index = _sortColumn;
    final rows = List.of(widget.rows);
    if (index == null || index >= widget.columns.length) return rows;
    final compare = widget.columns[index].compare;
    if (compare == null) return rows;
    mergeSort<T>(rows, compare: _ascending ? compare : (a, b) => compare(b, a));
    return rows;
  }

  void _sort(int index, bool ascending) {
    setState(() {
      _sortColumn = index;
      _ascending = ascending;
    });
    final order = ascending ? 'ascending' : 'descending';
    Announcer.announceNow(
      context,
      'Sorted by ${widget.columns[index].label}, $order',
    );
  }

  Widget _sortIcon(BuildContext context, bool sorted, bool ascending) {
    // A static arrow: no animation, so it also respects reduce motion.
    if (!sorted) return const SizedBox(width: 18);
    return ExcludeSemantics(
      child: Icon(
        ascending ? Icons.arrow_upward : Icons.arrow_downward,
        size: 18,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final columns = [
      for (final (i, c) in widget.columns.indexed)
        DataColumn(
          numeric: c.numeric,
          label: Text(
            c.label,
            semanticsLabel: _sortColumn == i
                ? '${c.label}, sorted ${_ascending ? 'ascending' : 'descending'}'
                : c.label,
          ),
          onSort: c.compare == null ? null : _sort,
        ),
    ];
    final rows = [
      for (final row in _sorted)
        DataRow(
          key: widget.rowKey == null ? null : ValueKey(widget.rowKey!(row)),
          cells: [for (final c in widget.columns) DataCell(c.cell(row))],
        ),
    ];
    return LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minWidth: constraints.hasBoundedWidth ? constraints.maxWidth : 0,
          ),
          child: DataTable(
            columns: columns,
            rows: rows,
            sortColumnIndex: _sortColumn,
            sortAscending: _ascending,
            sortIconBuilder: _sortIcon,
            showCheckboxColumn: false,
            dataRowMinHeight: kMinInteractiveDimension,
            dataRowMaxHeight: double.infinity,
            headingRowHeight: MediaQuery.textScalerOf(context).scale(24) + 32,
          ),
        ),
      ),
    );
  }
}
