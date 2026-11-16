// Copyright (C) 2026 Chuck Talk <chuck@nordheim.online>
// This file is part of SysdSafe.
//
// SysdSafe is free software: you can redistribute it and/or modify
// it under the terms of the GNU Affero General Public License as
// published by the Free Software Foundation, version 3.
//
// SysdSafe is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY. See the GNU AGPL v3 for details.

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:sysdsafe/hardening.dart';
import 'package:sysdsafe/scanner.dart';
import 'package:sysdsafe/state.dart';
import 'package:sysdsafe/ui/service_detail.dart';

/// A widget that displays a list of systemd services analyzed by the scanner.
///
/// It supports dynamic filtering by service name and risk classification (e.g. UNSAFE, EXPOSED, OK).
/// Services are sorted by urgency level (exposure level descending), then alphabetically.
class ServiceListScreen extends StatefulWidget {
  const ServiceListScreen({required this.services, super.key});
  final List<SystemdService> services;

  @override
  State<ServiceListScreen> createState() => _ServiceListScreenState();
}

class _ServiceListScreenState extends State<ServiceListScreen> {
  final ScrollController _scrollController = ScrollController();
  String searchQuery = '';
  String filterLevel = 'ALL';

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _scrollToTop() {
    if (_scrollController.hasClients) {
      _scrollController.animateTo(
        0,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOut,
      );
    }
  }

  void _scrollToBottom() {
    if (_scrollController.hasClients) {
      _scrollController.animateTo(
        _scrollController.position.maxScrollExtent,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOut,
      );
    }
  }

  /// Converts the string risk level into a numeric score for sorting purposes.
  int _urgencyValue(String level) {
    switch (level) {
      case 'UNSAFE':
        return 4;
      case 'EXPOSED':
        return 3;
      case 'MEDIUM':
        return 2;
      case 'OK':
        return 1;
      default:
        return 0;
    }
  }

  @override
  Widget build(BuildContext context) {
    final appState = Provider.of<AppState>(context);

    final filtered = widget.services.where((s) {
      final matchesQuery = s.name.toLowerCase().contains(
        searchQuery.toLowerCase(),
      );
      final matchesLevel =
          filterLevel == 'ALL' || s.exposureLevel == filterLevel;
      return matchesQuery && matchesLevel;
    }).toList();

    filtered.sort((a, b) {
      final urgencyA = _urgencyValue(a.exposureLevel);
      final urgencyB = _urgencyValue(b.exposureLevel);
      if (urgencyA != urgencyB) {
        return urgencyB.compareTo(urgencyA); // Highest to lowest urgency
      }
      return a.name.toLowerCase().compareTo(
        b.name.toLowerCase(),
      ); // A to Z alphabetical
    });

    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: TextField(
                  decoration: InputDecoration(
                    labelText: 'Search Services',
                    prefixIcon: const Icon(Icons.search),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  onChanged: (val) {
                    setState(() {
                      searchQuery = val;
                    });
                  },
                ),
              ),
              const SizedBox(width: 16),
              DropdownButton<String>(
                value: filterLevel,
                items: ['ALL', 'UNSAFE', 'EXPOSED', 'MEDIUM', 'OK']
                    .map(
                      (element) => DropdownMenuItem(
                        value: element,
                        child: Text(element),
                      ),
                    )
                    .toList(),
                onChanged: (val) {
                  setState(() {
                    if (val != null) filterLevel = val;
                  });
                },
              ),
              const SizedBox(width: 8),
              IconButton(
                icon: const Icon(Icons.arrow_upward),
                tooltip: 'Scroll to Top',
                onPressed: _scrollToTop,
              ),
              IconButton(
                icon: const Icon(Icons.arrow_downward),
                tooltip: 'Scroll to Bottom',
                onPressed: _scrollToBottom,
              ),
            ],
          ),
          const SizedBox(height: 16),
          Expanded(
            child: Scrollbar(
              controller: _scrollController,
              thumbVisibility: true,
              trackVisibility: true,
              child: ListView.builder(
                controller: _scrollController,
                itemCount: filtered.length,
                itemBuilder: (context, index) {
                  final service = filtered[index];
                  final isProtected = Hardening.isProtectedService(service.name);
                  return Card(
                        margin: const EdgeInsets.symmetric(vertical: 6),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: ListTile(
                          leading: Icon(
                            Icons.security,
                            color: _getColor(service.exposureLevel),
                            size: 32,
                          ),
                          title: Text(
                            service.name,
                            style: TextStyle(
                              fontSize: appState.fontSizeBase + 2,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          subtitle: Text('Exposure: ${service.exposureScore}'),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (isProtected)
                                const Padding(
                                  padding: EdgeInsets.only(right: 8.0),
                                  child: Tooltip(
                                    message:
                                        'Protected Unit: First Do No Harm\nModification blocked to prevent lockout or failure.',
                                    child: Icon(
                                      Icons.shield,
                                      color: Colors.blueAccent,
                                      size: 20,
                                    ),
                                  ),
                                ),
                              Chip(
                                label: Text(
                                  service.exposureLevel,
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: appState.fontSizeBase - 2,
                                  ),
                                ),
                                backgroundColor: _getColor(service.exposureLevel),
                              ),
                            ],
                          ),
                      onTap: () {
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (context) =>
                                ServiceDetailScreen(service: service),
                          ),
                        );
                      },
                    ),
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Helper method that maps the string risk level to a themed visual color.
  Color _getColor(String level) {
    switch (level) {
      case 'UNSAFE':
        return Colors.redAccent;
      case 'EXPOSED':
        return Colors.orangeAccent;
      case 'MEDIUM':
        return Colors.yellow[700]!;
      case 'OK':
        return Colors.green;
      default:
        return Colors.grey;
    }
  }
}
