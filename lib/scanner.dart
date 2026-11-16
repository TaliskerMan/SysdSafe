// Copyright (C) 2026 Chuck Talk <chuck@nordheim.online>
// This file is part of SysdSafe.
//
// SysdSafe is free software: you can redistribute it and/or modify
// it under the terms of the GNU Affero General Public License as
// published by the Free Software Foundation, version 3.
//
// SysdSafe is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY. See the GNU AGPL v3 for details.

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:sysdsafe/logging.dart';
import 'package:sysdsafe/paths.dart';

/// Model class representing a Systemd unit service scanned by Systemd scanner.
class SystemdService {
  /// Constructor for [SystemdService].
  SystemdService({
    required this.name,
    required this.description,
    required this.exposureScore,
    required this.exposureLevel,
    required this.icon,
  });

  /// Name of the Systemd service unit.
  final String name;

  /// Service description.
  final String description;

  /// Overall exposure rating score.
  final double exposureScore;

  /// Descriptive exposure level assessment (e.g., OK, MEDIUM, EXPOSED, UNSAFE).
  final String exposureLevel;

  /// String/Unicode representation of the status emoticon.
  final String icon;
}

/// Model class representing an active vulnerability or security weakness in a service unit.
class Vulnerability {
  /// Constructor for [Vulnerability].
  Vulnerability({
    required this.name,
    required this.description,
    required this.exposure,
  });

  /// The Systemd configuration directive that is missing or insecurely set.
  final String name;

  /// The security risk description.
  final String description;

  /// Exposure impact score.
  final double exposure;
}

/// Scanner service wrapper to run `systemd-analyze security` command analysis.
class SystemdScanner {
  /// Scan all Systemd services and output detailed security status lists.
  ///
  /// Also exports the raw results to Audit/hardening_audit.json for offline viewing.
  /// (CP-ChangeComments: Added 10s execution timeout and robust error logging to prevent startup hangs)
  Future<List<SystemdService>> scanServices() async {
    var services = <SystemdService>[];
    try {
      final result = await Process.run('systemd-analyze', [
        'security',
        '--json=pretty',
      ]).timeout(
        const Duration(seconds: 10),
        onTimeout: () {
          LogService.error('systemd-analyze execution timed out after 10s');
          return ProcessResult(
            -1,
            -1,
            '',
            'systemd-analyze security timed out',
          );
        },
      );

      if (result.exitCode == 0) {
        final stdout = result.stdout as String;

        // Export to the per-user state dir (NOT the CWD; see paths.dart).
        final auditDir = await sysdsafeStateDir();
        final auditFile = File(p.join(auditDir.path, 'hardening_audit.json'));
        await auditFile.writeAsString(stdout);

        services = parseSecurityList(stdout);
      } else {
        LogService.error(
          'systemd-analyze failed with exit code ${result.exitCode}: ${result.stderr}',
        );
      }
    } catch (error) {
      LogService.error('Error scanning services: $error');
    }
    return services;
  }

  /// Parses the JSON emitted by `systemd-analyze security --json=pretty` (the
  /// all-services overview) into [SystemdService] records. Pure function so it
  /// can be unit-tested against captured sample output.
  static List<SystemdService> parseSecurityList(String jsonStr) {
    final services = <SystemdService>[];
    final List<dynamic> jsonList = jsonDecode(jsonStr);
    for (final item in jsonList) {
      final String name = item['unit'] ?? '';
      final score =
          double.tryParse(item['exposure']?.toString() ?? '0.0') ?? 0.0;
      final String level = item['predicate'] ?? 'UNKNOWN';
      final String icon = item['happy'] ?? '';
      services.add(
        SystemdService(
          name: name,
          description: 'System service: $name',
          exposureScore: score,
          exposureLevel: level,
          icon: icon,
        ),
      );
    }
    return services;
  }

  /// Scan the security details and retrieve vulnerabilities for the specified service name.
  Future<List<Vulnerability>> scanServiceDetails(String serviceName) async {
    var vulnerabilities = <Vulnerability>[];
    try {
      // ShadowAgent Rule: Prevent Option Injection
      // Insert '--' before user-controlled input so a maliciously named service (e.g. "--help")
      // is treated as an argument rather than a command flag.
      final result = await Process.run('systemd-analyze', [
        'security',
        '--json=pretty',
        '--',
        serviceName,
      ]);
      if (result.exitCode == 0) {
        vulnerabilities = parseServiceDetails(result.stdout as String);
      }
    } catch (error) {
      LogService.error('Error getting service details: $error');
    }
    return vulnerabilities;
  }

  /// Parses the per-service JSON from `systemd-analyze security <unit>` into the
  /// list of unset, exposure-bearing directives. Pure function so it can be
  /// unit-tested against captured sample output.
  static List<Vulnerability> parseServiceDetails(String jsonStr) {
    final vulnerabilities = <Vulnerability>[];
    final List<dynamic> jsonList = jsonDecode(jsonStr);
    for (final item in jsonList) {
      // A vulnerability is present if 'set' is false (the directive is NOT set).
      if (item['set'] == false) {
        final exposure =
            double.tryParse(item['exposure']?.toString() ?? '0.0') ?? 0.0;
        if (exposure > 0) {
          vulnerabilities.add(
            Vulnerability(
              name: item['name'] ?? '',
              description: item['description'] ?? '',
              exposure: exposure,
            ),
          );
        }
      }
    }
    return vulnerabilities;
  }
}
