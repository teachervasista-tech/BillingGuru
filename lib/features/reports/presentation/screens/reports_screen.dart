import 'package:flutter/material.dart';

import '../widgets/reports_dashboard_section.dart';

class ReportsScreen extends StatelessWidget {
  const ReportsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Reports')),
      // The section is its own scrolling list; nesting it in another ListView
      // gave it unbounded height and the screen failed to render.
      body: const ReportsDashboardSection(showTitle: false),
    );
  }
}
