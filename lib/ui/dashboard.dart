// Copyright (C) 2026 Chuck Talk <chuck@nordheim.online>
// This file is part of SysdSafe.
//
// SysdSafe is free software: you can redistribute it and/or modify
// it under the terms of the GNU Affero General Public License as
// published by the Free Software Foundation, version 3.
//
// SysdSafe is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY. See the GNU AGPL v3 for details.

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:sysdsafe/scanner.dart';
import 'package:sysdsafe/state.dart';

/// Screen widget that displays security exposure statistics and charts.
class DashboardScreen extends StatefulWidget {
  /// Constructor for [DashboardScreen].
  const DashboardScreen({required this.services, super.key});

  /// The collection of scanned Systemd services.
  final List<SystemdService> services;

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  final ScrollController _scrollController = ScrollController();

  int get unsafeCount =>
      widget.services.where((s) => s.exposureLevel == 'UNSAFE').length;
  int get exposedCount =>
      widget.services.where((s) => s.exposureLevel == 'EXPOSED').length;
  int get mediumCount =>
      widget.services.where((s) => s.exposureLevel == 'MEDIUM').length;
  int get okCount =>
      widget.services.where((s) => s.exposureLevel == 'OK').length;

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final appState = Provider.of<AppState>(context);

    return Scrollbar(
      controller: _scrollController,
      thumbVisibility: true,
      trackVisibility: true,
      child: SingleChildScrollView(
        controller: _scrollController,
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
          Text(
            'System Security Overview',
            style: TextStyle(
              fontSize: appState.fontSizeBase + 10,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 24),
          Row(
            children: [
              Expanded(
                child: Card(
                  elevation: 4,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      children: [
                        Text(
                          'Total Services',
                          style: TextStyle(fontSize: appState.fontSizeBase + 2),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          '${widget.services.length}',
                          style: TextStyle(
                            fontSize: appState.fontSizeBase + 24,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 24),
              Expanded(
                child: Card(
                  elevation: 4,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      children: [
                        Text(
                          'Overall Status',
                          style: TextStyle(fontSize: appState.fontSizeBase + 2),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          unsafeCount > 10 ? 'VULNERABLE' : 'FAIR',
                          style: TextStyle(
                            fontSize: appState.fontSizeBase + 20,
                            fontWeight: FontWeight.w900,
                            color: unsafeCount > 10
                                ? Colors.redAccent
                                : Colors.orangeAccent,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 32),
          SizedBox(
            height: 340,
            // CP-ChangeComments: Replaced infinite CircularProgressIndicator with a clear empty state
            child: widget.services.isEmpty
                ? Center(
                    child: Card(
                      elevation: 2,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.info_outline,
                              size: 48,
                              color: Colors.blueAccent,
                            ),
                            const SizedBox(height: 16),
                            Text(
                              'No Systemd Services Scanned',
                              style: TextStyle(
                                fontSize: appState.fontSizeBase + 4,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              'No active systemd unit security analysis data is available. Ensure systemd is active on your host system.',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: appState.fontSizeBase,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  )
                : Row(
                    children: [
                      Expanded(
                        child: PieChart(
                          PieChartData(
                            sectionsSpace: 2,
                            centerSpaceRadius: 60,
                            sections: [
                              PieChartSectionData(
                                color: Colors.redAccent,
                                value: unsafeCount.toDouble(),
                                title: 'Unsafe',
                                radius: 50,
                                titleStyle: TextStyle(
                                  fontSize: appState.fontSizeBase,
                                  fontWeight: FontWeight.bold,
                                  color: Colors.white,
                                ),
                              ),
                              PieChartSectionData(
                                color: Colors.orangeAccent,
                                value: exposedCount.toDouble(),
                                title: 'Exposed',
                                radius: 50,
                                titleStyle: TextStyle(
                                  fontSize: appState.fontSizeBase,
                                  fontWeight: FontWeight.bold,
                                  color: Colors.white,
                                ),
                              ),
                              PieChartSectionData(
                                color: Colors.yellow[700],
                                value: mediumCount.toDouble(),
                                title: 'Medium',
                                radius: 50,
                                titleStyle: TextStyle(
                                  fontSize: appState.fontSizeBase,
                                  fontWeight: FontWeight.bold,
                                  color: Colors.white,
                                ),
                              ),
                              PieChartSectionData(
                                color: Colors.greenAccent,
                                value: okCount.toDouble(),
                                title: 'OK',
                                radius: 50,
                                titleStyle: TextStyle(
                                  fontSize: appState.fontSizeBase,
                                  fontWeight: FontWeight.bold,
                                  color: Colors.black,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _buildLegend(
                              'UNSAFE',
                              Colors.redAccent,
                              unsafeCount,
                              appState.fontSizeBase,
                            ),
                            _buildLegend(
                              'EXPOSED',
                              Colors.orangeAccent,
                              exposedCount,
                              appState.fontSizeBase,
                            ),
                            _buildLegend(
                              'MEDIUM',
                              Colors.yellow[700]!,
                              mediumCount,
                              appState.fontSizeBase,
                            ),
                            _buildLegend(
                              'OK',
                              Colors.greenAccent,
                              okCount,
                              appState.fontSizeBase,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
            ),
          ],
        ),
      ),
    );
  }

  /// Build a colored legend item containing status text label and counts.
  Widget _buildLegend(
    String label,
    Color color,
    int count,
    double baseFontSize,
  ) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Container(width: 16, height: 16, color: color),
          const SizedBox(width: 8),
          Text(
            '$label: $count',
            style: TextStyle(
              fontSize: baseFontSize + 2,
              fontWeight: FontWeight.bold,
            ),
          ),
        ],
      ),
    );
  }
}
