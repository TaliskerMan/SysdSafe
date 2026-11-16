// Copyright (C) 2026 Chuck Talk <chuck@nordheim.online>
// This file is part of SysdSafe.
//
// SysdSafe is free software: you can redistribute it and/or modify
// it under the terms of the GNU Affero General Public License as
// published by the Free Software Foundation, version 3.
//
// SysdSafe is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY. See the GNU AGPL v3 for details.

import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:sysdsafe/paths.dart';

/// Service class that provides centralized logging for the SysdSafe application.
///
/// Writes sanitized messages to a local file in the state directory with a
/// 5 MiB rotation cap and 0600 permissions, plus standard debug console output.
class LogService {
  factory LogService() => _instance;
  LogService._internal();
  static final LogService _instance = LogService._internal();

  /// Maximum size in bytes before rotating `app.log` to `app.log.1` (5 MiB).
  static const int maxLogBytes = 5 * 1024 * 1024;

  File? _logFile;

  /// Sanitizes CR/LF control characters to prevent log forgery (CWE-117).
  static String sanitize(String input) {
    return input.replaceAll('\r', r'\r').replaceAll('\n', r'\n');
  }

  /// Initialize the logging service.
  ///
  /// Resolves the state directory (see [sysdsafeStateDir]: `/var/lib/sysdsafe`
  /// when running as root), creating it if needed, and establishes the target
  /// log file handle with restrictive permissions.
  Future<void> init() async {
    final stateDir = await sysdsafeStateDir();
    final file = File('${stateDir.path}/app.log');
    _logFile = file;
    if (!await file.exists()) {
      await file.create(recursive: true);
    }
    if (Platform.isLinux || Platform.isMacOS) {
      try {
        await Process.run('/usr/bin/chmod', ['0600', file.path]);
      } catch (_) {}
    }
  }

  /// Full path of the log file, or null before [init].
  static String? get logFilePath => _instance._logFile?.path;

  void _rotateIfNeeded(File file) {
    try {
      if (file.existsSync() && file.lengthSync() >= maxLogBytes) {
        final rotated = File('${file.path}.1');
        if (rotated.existsSync()) {
          rotated.deleteSync();
        }
        file.renameSync(rotated.path);
      }
    } catch (_) {}
  }

  void _log(String level, String message) {
    final timestamp = DateTime.now().toUtc().toIso8601String();
    final safeMessage = sanitize(message);
    final logLine = '[$timestamp] [$level] $safeMessage';

    // Print to console for development/debug
    debugPrint(logLine);

    final file = _logFile;
    if (file != null) {
      _rotateIfNeeded(file);
      file.writeAsStringSync('$logLine\n', mode: FileMode.append);
    }
  }

  /// Log an information message.
  static void info(String message) {
    _instance._log('INFO', message);
  }

  /// Log a warning message.
  static void warning(String message) {
    _instance._log('WARN', message);
  }

  /// Log an error message.
  static void error(String message) {
    _instance._log('ERROR', message);
  }

  /// Read and return the complete contents of the application log file.
  static Future<String> getLogContents() async {
    if (_instance._logFile != null && await _instance._logFile!.exists()) {
      return _instance._logFile!.readAsString();
    }
    return 'No logs found.';
  }
}
