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
import 'package:sysdsafe/logging.dart';

/// Model class representing a Systemd directive parsed from manual pages.
class ParsedDirective {
  /// Constructor for [ParsedDirective].
  ParsedDirective({
    required this.directive,
    required this.explanationMarkdown,
    required this.snippet,
  });

  /// Name of the directive (e.g., ProtectSystem).
  final String directive;

  /// Formatted explanation in Markdown.
  final String explanationMarkdown;

  /// Code snippet demonstrating how to configure the directive.
  final String snippet;
}

/// Service class that parses systemd directive manuals using `pandoc`.
class ManParserService {
  final List<String> targetManPages = [
    'systemd.exec',
    'systemd.resource-control',
    'systemd.kill',
    'systemd.service',
    'systemd.unit',
  ];

  Future<String?> _convertManPageToMarkdown(String page) async {
    final pathResult = await Process.run('man', ['-w', page]);
    if (pathResult.exitCode != 0) return null;

    final path = (pathResult.stdout as String).trim();
    if (path.isEmpty) return null;

    if (path.endsWith('.gz')) {
      final zcatProcess = await Process.start('zcat', [path]);
      final pandocProcess = await Process.start('pandoc', [
        '-f',
        'man',
        '-t',
        'markdown',
      ]);
      await zcatProcess.stdout.pipe(pandocProcess.stdin);
      final pandocOutput = await pandocProcess.stdout
          .transform(const SystemEncoding().decoder)
          .join();
      final exitCode = await pandocProcess.exitCode;
      return exitCode == 0 ? pandocOutput : null;
    }

    final pandocResult = await Process.run('pandoc', [
      '-f',
      'man',
      '-t',
      'markdown',
      path,
    ]);
    return pandocResult.exitCode == 0 ? pandocResult.stdout as String : null;
  }

  Future<List<ParsedDirective>> parseAll({
    void Function(double)? onProgress,
  }) async {
    final allDirectives = <ParsedDirective>[];
    final total = targetManPages.length;
    var current = 0;

    for (final page in targetManPages) {
      try {
        final markdown = await _convertManPageToMarkdown(page);
        if (markdown != null) {
          allDirectives.addAll(_parseMarkdown(markdown));
        }
      } catch (error) {
        LogService.error('Error parsing man page $page: $error');
      }
      current++;
      onProgress?.call(current / total);
    }

    return allDirectives;
  }

  static void _flushDirective(
    List<ParsedDirective> parsed,
    String? directive,
    List<String> explanation,
  ) {
    if (directive == null || explanation.isEmpty) return;
    parsed.add(
      ParsedDirective(
        directive: directive,
        explanationMarkdown: explanation.join('\n').trim(),
        snippet: '$directive=...',
      ),
    );
  }

  /// Parse the markdown text content converted from the manual page.
  List<ParsedDirective> _parseMarkdown(String markdown) {
    final parsed = <ParsedDirective>[];
    final lines = markdown.split('\n');

    String? currentDirective;
    var currentExplanation = <String>[];
    final directiveRegex = RegExp(r'^\*([A-Za-z0-9]+)=\*$');

    for (final line in lines) {
      final match = directiveRegex.firstMatch(line.trim());
      if (match != null) {
        _flushDirective(parsed, currentDirective, currentExplanation);
        currentDirective = match.group(1);
        currentExplanation = [];
      } else if (line.startsWith('# ')) {
        _flushDirective(parsed, currentDirective, currentExplanation);
        currentDirective = null;
        currentExplanation = [];
      } else if (currentDirective != null) {
        currentExplanation.add(line.replaceFirst(RegExp(r'^>\s?'), ''));
      }
    }

    _flushDirective(parsed, currentDirective, currentExplanation);
    return parsed;
  }
}
