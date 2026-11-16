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

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:sysdsafe/database.dart';
import 'package:sysdsafe/engine/recommendations.dart';
import 'package:sysdsafe/hardening.dart';
import 'package:sysdsafe/logging.dart';
import 'package:sysdsafe/paths.dart';
import 'package:sysdsafe/scanner.dart';
import 'package:sysdsafe/state.dart';

/// Absolute path to the installed privileged helper. When present (i.e. the
/// `.deb` is installed), apply/revert run `pkexec <helper> ...`, which polkit
/// matches to the named `online.nordheim.sysdsafe.*` actions so the user sees a
/// clear authorization prompt. When absent (e.g. `flutter run` during
/// development), we fall back to an inline, injection-safe `pkexec sh -c`.
const String kSysdSafeHelper = '/usr/lib/sysdsafe/sysdsafe-helper';

/// A screen displaying details, analyzed vulnerabilities, and hardening recommendations
/// for a specific systemd service.
///
/// It supports manual hardening copy/paste snippets, automated low-risk tier-1
/// hardening via [Process.run] (with safety backups), and reversion of fixes.
class ServiceDetailScreen extends StatefulWidget {
  const ServiceDetailScreen({
    required this.service,
    this.initialVulnerabilities,
    super.key,
  });
  final SystemdService service;
  final List<Vulnerability>? initialVulnerabilities;

  @override
  State<ServiceDetailScreen> createState() => _ServiceDetailScreenState();
}

class _ServiceDetailScreenState extends State<ServiceDetailScreen> {
  final ScrollController _scrollController = ScrollController();
  final scanner = SystemdScanner();
  List<Vulnerability> vulnerabilities = [];
  bool isLoading = true;

  // CP-ChangeComments: Added pagination state for Tier 1 Quick Wins parameter review
  int _tier1Page = 0;
  static const int _pageSize = 2;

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

  @override
  void initState() {
    super.initState();
    if (widget.initialVulnerabilities != null) {
      vulnerabilities = widget.initialVulnerabilities!;
      isLoading = false;
    } else {
      _loadDetails();
    }
  }

  /// Scans the service vulnerabilities and updates the UI state.
  Future<void> _loadDetails() async {
    final vulns = await scanner.scanServiceDetails(widget.service.name);
    setState(() {
      vulnerabilities = vulns;
      isLoading = false;
    });
  }

  void _showSnackBarIfMounted(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<bool> _captureAndSaveBackup(String serviceName) async {
    try {
      final catResult = await Process.run('systemctl', [
        'cat',
        '--',
        serviceName,
      ]);
      if (catResult.exitCode != 0) {
        throw Exception(
          'Systemctl cat failed. Aborting auto-fix to ensure system safety.',
        );
      }

      final originalContent = catResult.stdout.toString();
      LogService.info('Backing up $serviceName before auto-fix...');

      await DatabaseHelper.instance.backupServiceState(
        serviceName,
        originalContent,
      );

      final backupDir = await sysdsafeBackupDir();
      final backupFile = File('${backupDir.path}/$serviceName.backup');
      await backupFile.writeAsString(originalContent);
      LogService.info('Backup saved to ${backupFile.path}');
      return true;
    } catch (error) {
      LogService.error('Backup failed for $serviceName: $error');
      _showSnackBarIfMounted('Auto-Fix aborted due to backup failure: $error');
      return false;
    }
  }

  Future<void> _executePrivilegedAutoFix({
    required String serviceName,
    required String dirPath,
    required String filePath,
    required String fileContent,
    required bool wasActive,
  }) async {
    try {
      final result = await _runPrivileged(
        helperArgs: ['apply', dirPath, filePath, serviceName, fileContent],
        fallbackScript:
            r'mkdir -p "$1" && printf "%s" "$2" > "$3" && systemctl daemon-reload && systemctl try-restart -- "$4"',
        fallbackArgs: [dirPath, fileContent, filePath, serviceName],
      );
      if (result.exitCode == 0) {
        LogService.info('Auto-Fix applied successfully for $serviceName');
        _showSnackBarIfMounted('Auto-Fix applied successfully! Backups saved.');
        await _verifyHealthAndOfferRevert(serviceName, wasActive);
      } else {
        LogService.error('Auto-Fix failed for $serviceName: ${result.stderr}');
        _showSnackBarIfMounted('Failed: ${result.stderr}');
      }
    } catch (error) {
      _showSnackBarIfMounted('Error: $error');
    }
  }

  /// Performs low-risk Tier 1 hardening changes automatically on the targeted systemd service.
  Future<void> _applyAutoFix(List<HardeningAdvice> tier1Advice) async {
    final serviceName = widget.service.name;

    if (!Hardening.isSafeServiceName(serviceName)) {
      _showSnackBarIfMounted('Error: Invalid service name format.');
      return;
    }

    if (Hardening.isProtectedService(serviceName)) {
      LogService.warning('Auto-fix refused for protected service $serviceName');
      _showSnackBarIfMounted(
        '$serviceName is protected: auto-fix is disabled because it can lock you out.',
      );
      return;
    }

    final fileContent = Hardening.buildDropInContent(tier1Advice);
    if (!Hardening.isAllowedTier1Content(fileContent)) {
      LogService.error('Refusing drop-in with non-Tier-1 lines for $serviceName');
      _showSnackBarIfMounted(
        'Auto-fix aborted: only Tier 1 settings can be applied automatically.',
      );
      return;
    }

    final dirPath = '/etc/systemd/system/$serviceName.d';
    final filePath = '$dirPath/sysdsafe-tier1.conf';
    final wasActive = await _isServiceActive(serviceName);

    setState(() => isLoading = true);

    final backedUp = await _captureAndSaveBackup(serviceName);
    if (!backedUp) {
      setState(() => isLoading = false);
      return;
    }

    await _executePrivilegedAutoFix(
      serviceName: serviceName,
      dirPath: dirPath,
      filePath: filePath,
      fileContent: fileContent,
      wasActive: wasActive,
    );
    await _loadDetails();
  }

  /// Displays a mandatory safety warning dialog before auto-fixing, ensuring the user
  /// reviews all proposed parameter changes and acknowledges the single-service change rule.
  /// (CP-ChangeComments: Enforces single service change safety warning dialog per user requirements)
  Future<void> _confirmAndApplyAutoFix(
    List<HardeningAdvice> adviceList,
    AppState appState,
  ) async {
    final serviceName = widget.service.name;

    // Single-service change policy check
    if (appState.lastModifiedService != null &&
        appState.lastModifiedService != serviceName) {
      final proceed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Row(
            children: [
              Icon(Icons.warning_amber_rounded, color: Colors.orangeAccent),
              SizedBox(width: 8),
              Expanded(child: Text('Active Service Change Warning')),
            ],
          ),
          content: Text(
            'You previously modified "${appState.lastModifiedService}".\n\n'
            'SAFETY RULE: First, do no harm.\n'
            'We strongly recommend testing and restarting your system to verify "${appState.lastModifiedService}" before hardening another service.\n\n'
            'Do you still want to proceed with hardening "$serviceName"?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.of(context).pop(true),
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.orangeAccent,
              ),
              child: const Text('Proceed Anyway'),
            ),
          ],
        ),
      );

      if (proceed != true) return;
    }

    if (!mounted) return;

    // Confirmation & Parameter Review Dialog
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: Row(
            children: [
              const Icon(Icons.shield_outlined, color: Colors.green),
              const SizedBox(width: 8),
              Expanded(
                child: Text('Review Quick Wins: $serviceName'),
              ),
            ],
          ),
          content: SizedBox(
            width: double.maxFinite,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.amber.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: Colors.amber),
                  ),
                  child: const Row(
                    children: [
                      Icon(Icons.warning, color: Colors.amber, size: 20),
                      SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'SAFETY WARNING: Please make changes to ONLY ONE service at a time. Restart and test system functionality before modifying another service.',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 13,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  'The following ${adviceList.length} low-risk parameter(s) will be applied to $serviceName:',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 8),
                Flexible(
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: adviceList.length,
                    itemBuilder: (context, index) {
                      final advice = adviceList[index];
                      return Card(
                        margin: const EdgeInsets.symmetric(vertical: 4),
                        child: ListTile(
                          dense: true,
                          title: Text(
                            advice.snippet,
                            style: const TextStyle(
                              fontFamily: 'monospace',
                              fontWeight: FontWeight.bold,
                              color: Colors.green,
                            ),
                          ),
                          subtitle: Text(advice.humanQuestion),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancel'),
            ),
            ElevatedButton.icon(
              onPressed: () => Navigator.of(context).pop(true),
              icon: const Icon(Icons.check),
              label: const Text('Confirm & Apply Auto-Fix'),
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.green,
                foregroundColor: Colors.white,
              ),
            ),
          ],
        );
      },
    );

    if (confirmed == true) {
      appState.setLastModifiedService(serviceName);
      await _applyAutoFix(adviceList);
    }
  }

  /// Runs a privileged operation. When running as root, executes directly;
  /// otherwise invokes PolicyKit via `pkexec`. Prefers the installed polkit
  /// helper (`kSysdSafeHelper`), falling back to an inline script.
  Future<ProcessResult> _runPrivileged({
    required List<String> helperArgs,
    required String fallbackScript,
    required List<String> fallbackArgs,
  }) async {
    final isRoot = Platform.isLinux &&
        Process.runSync('id', ['-u']).stdout.toString().trim() == '0';

    if (File(kSysdSafeHelper).existsSync()) {
      if (isRoot) {
        return Process.run(kSysdSafeHelper, helperArgs);
      }
      return Process.run('pkexec', [kSysdSafeHelper, ...helperArgs]);
    }
    // ShadowAgent Rule: never interpolate user-controlled values into the
    // script; pass them as positional arguments after `--`.
    if (isRoot) {
      return Process.run('sh', [
        '-c',
        fallbackScript,
        '--',
        ...fallbackArgs,
      ]);
    }
    return Process.run('pkexec', [
      'sh',
      '-c',
      fallbackScript,
      '--',
      ...fallbackArgs,
    ]);
  }

  /// Returns true if the given unit is currently `active`. Read-only and
  /// unprivileged; used to detect post-hardening degradation.
  Future<bool> _isServiceActive(String serviceName) async {
    try {
      final result = await Process.run('systemctl', [
        'is-active',
        '--',
        serviceName,
      ]);
      return result.stdout.toString().trim() == 'active';
    } catch (_) {
      return false;
    }
  }

  /// How long after an apply SysdSafe checks the service a second time.
  /// Many services fail a few seconds after start (config parse, a socket
  /// they can no longer open), which an immediate check misses.
  static const Duration _delayedHealthCheck = Duration(seconds: 20);

  /// Returns a description of the problem if [serviceName] has failed or is no
  /// longer active, or null if it looks healthy.
  Future<String?> _healthProblem(String serviceName) async {
    var failed = false;
    try {
      final isFailed = await Process.run('systemctl', [
        'is-failed',
        '--',
        serviceName,
      ]);
      // `is-failed` prints "failed" and exits 0 when the unit has failed.
      if (isFailed.stdout.toString().trim() == 'failed') failed = true;
    } catch (_) {}

    final stillActive = await _isServiceActive(serviceName);
    if (!failed && stillActive) return null;
    return 'failed=$failed, active=$stillActive';
  }

  void _offerRevert(String serviceName, String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        duration: const Duration(seconds: 15),
        backgroundColor: Colors.red.shade700,
        action: SnackBarAction(
          label: 'Revert now',
          textColor: Colors.white,
          onPressed: _revertAutoFix,
        ),
      ),
    );
  }

  /// After an apply, checks whether a previously-active service has failed or
  /// stopped — immediately, and again after [_delayedHealthCheck] — and if so
  /// offers a one-tap revert. This only sees whether the service keeps
  /// running; it cannot tell whether every feature still works.
  Future<void> _verifyHealthAndOfferRevert(
    String serviceName,
    bool wasActive,
  ) async {
    if (!wasActive) return; // Nothing to degrade if it wasn't running.

    final problem = await _healthProblem(serviceName);
    if (problem != null) {
      LogService.error(
        'Service $serviceName is no longer healthy after hardening '
        '($problem). Offering revert.',
      );
      _offerRevert(
        serviceName,
        '"$serviceName" did not stay healthy after hardening.',
      );
      return;
    }

    // Second look, without blocking the screen. If the user has left this
    // screen the result is still logged; the Backups tab can restore it.
    Future<void>.delayed(_delayedHealthCheck, () async {
      final later = await _healthProblem(serviceName);
      if (later == null) {
        LogService.info(
          '$serviceName still healthy ${_delayedHealthCheck.inSeconds}s after hardening',
        );
        return;
      }
      LogService.error(
        'Service $serviceName failed ${_delayedHealthCheck.inSeconds}s after '
        'hardening ($later). Offering revert.',
      );
      _offerRevert(
        serviceName,
        '"$serviceName" stopped working ${_delayedHealthCheck.inSeconds} seconds after hardening.',
      );
    });
  }

  /// Reverts any automatically applied Tier 1 hardening configuration by removing the
  /// corresponding configuration file and reloading/restarting the service.
  Future<void> _revertAutoFix() async {
    final serviceName = widget.service.name;

    // ShadowAgent Rule: Input Validation & Path Traversal Prevention
    if (!Hardening.isSafeServiceName(serviceName)) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Error: Invalid service name format.')),
        );
      }
      return;
    }

    final filePath = '/etc/systemd/system/$serviceName.d/sysdsafe-tier1.conf';

    setState(() => isLoading = true);
    try {
      final result = await _runPrivileged(
        helperArgs: ['revert', filePath, serviceName],
        // Dev fallback: injection-safe inline script ('--' guards option
        // injection on both rm and systemctl).
        fallbackScript:
            r'rm -f -- "$1" && systemctl daemon-reload && systemctl try-restart -- "$2"',
        fallbackArgs: [filePath, serviceName],
      );
      if (result.exitCode == 0) {
        LogService.info('Auto-Fix reverted successfully for $serviceName');
        final backupDir = await sysdsafeBackupDir();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                'Auto-Fix reverted. The original definition is kept in ${backupDir.path}/',
              ),
            ),
          );
        }
      } else {
        LogService.error('Revert failed for $serviceName: ${result.stderr}');
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Revert failed: ${result.stderr}')),
          );
        }
      }
    } catch (error) {
      LogService.error('Revert execution error for $serviceName: $error');
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Error: $error')));
      }
    }
    await _loadDetails();
  }

  Map<int, List<HardeningAdvice>> _groupAdviceByTier() {
    final tieredAdvice = <int, List<HardeningAdvice>>{1: [], 2: [], 3: []};
    for (final vuln in vulnerabilities) {
      final advice = RecommendationEngine.getAdvice(vuln.name);
      tieredAdvice[advice.tier]?.add(advice);
    }
    return tieredAdvice;
  }

  Widget _buildSafetyWarningBanner(AppState appState, bool isDark) {
    final fgColor = isDark ? Colors.white : Colors.amber[900];
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Card(
        color: isDark ? Colors.amber[900] : Colors.amber[100],
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.warning_amber_rounded, color: fgColor),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'SAFETY WARNING: First, do no harm.\nPlease make changes one at a time and restart your system to rescan before making several modifications at once. This ensures you do not accidentally lock yourself out of required functionality.',
                  style: TextStyle(
                    fontSize: appState.fontSizeBase,
                    color: fgColor,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildProtectedServiceCard(AppState appState, bool isDark) {
    final borderColor = isDark ? Colors.redAccent : Colors.red;
    final cardColor = isDark ? Colors.red[950] : Colors.red[50];
    final iconColor = isDark ? Colors.redAccent : Colors.red[800];
    final headingColor = isDark ? Colors.white : Colors.red[900];
    final reasonColor = isDark ? Colors.red[100] : Colors.red[900];
    final subColor = isDark ? Colors.grey[300] : Colors.red[800];

    return Card(
      elevation: 3,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: borderColor, width: 1.5),
      ),
      color: cardColor,
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.gpp_bad, color: iconColor, size: 28),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'FIRST DO NO HARM — DO NOT MODIFY',
                    style: TextStyle(
                      fontSize: appState.fontSizeBase + 3,
                      fontWeight: FontWeight.bold,
                      letterSpacing: 0.5,
                      color: headingColor,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              Hardening.getProtectionReason(widget.service.name),
              style: TextStyle(
                fontSize: appState.fontSizeBase + 1,
                fontWeight: FontWeight.w600,
                height: 1.4,
                color: reasonColor,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              'SysdSafe has permanently disabled auto-fix for this unit. Attempting to sandbox or modify directives on ${widget.service.name} will break essential host operations, prevent recovery, or lock you out of your system.',
              style: TextStyle(
                fontSize: appState.fontSizeBase,
                fontStyle: FontStyle.italic,
                height: 1.3,
                color: subColor,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildManualInstructionsCard(AppState appState, bool isDark) {
    return Card(
      color: isDark ? Colors.grey[850] : Colors.blue[50],
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'How to Secure This Service',
              style: TextStyle(
                fontSize: appState.fontSizeBase + 4,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              '1. Open terminal.\n'
              '2. Run `sudo systemctl edit ${widget.service.name}`.\n'
              '3. Answer the questions below and add the relevant snippets under [Service].\n'
              '4. Save and close, then run `sudo systemctl restart ${widget.service.name}`.',
              style: TextStyle(fontSize: appState.fontSizeBase),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _buildTier1Slivers(
    List<HardeningAdvice> tier1List,
    AppState appState,
    bool isDark,
    bool isDangerousService,
  ) {
    if (tier1List.isEmpty) return const [];
    final totalTier1 = tier1List.length;
    final totalPages = (totalTier1 / _pageSize).ceil();
    final safePage = _tier1Page.clamp(0, totalPages > 0 ? totalPages - 1 : 0);
    final pagedAdvice = tier1List
        .skip(safePage * _pageSize)
        .take(_pageSize)
        .toList();

    final header = isDangerousService
        ? _buildTierHeader(
            'Tier 1: Quick Wins (Low Risk) - AUTO-FIX DISABLED',
            Colors.green,
            appState,
          )
        : _buildTierHeaderWithActions(
            'Tier 1: Quick Wins (Low Risk)',
            Colors.green,
            appState,
            onAutoFix: () => _confirmAndApplyAutoFix(tier1List, appState),
            onRevert: _revertAutoFix,
          );

    return [
      header,
      SliverToBoxAdapter(child: _buildPaginationBar(totalTier1, appState)),
      SliverList(
        delegate: SliverChildBuilderDelegate(
          (context, index) => _buildAdviceCard(
            pagedAdvice[index],
            appState,
            isDark,
          ),
          childCount: pagedAdvice.length,
        ),
      ),
    ];
  }

  List<Widget> _buildSecondaryTierSlivers(
    List<HardeningAdvice> adviceList,
    String title,
    Color color,
    AppState appState,
    bool isDark,
  ) {
    if (adviceList.isEmpty) return const [];
    return [
      const SliverToBoxAdapter(child: SizedBox(height: 16)),
      _buildTierHeader(title, color, appState),
      SliverList(
        delegate: SliverChildBuilderDelegate(
          (context, index) => _buildAdviceCard(
            adviceList[index],
            appState,
            isDark,
          ),
          childCount: adviceList.length,
        ),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final appState = Provider.of<AppState>(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final tieredAdvice = _groupAdviceByTier();
    final isDangerousService = Hardening.isProtectedService(
      widget.service.name,
    );

    return Scaffold(
      appBar: AppBar(
        title: Text(widget.service.name),
        actions: [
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
      body: isLoading
          ? const Center(child: CircularProgressIndicator())
          : Padding(
              padding: const EdgeInsets.all(16),
              child: Scrollbar(
                controller: _scrollController,
                thumbVisibility: true,
                trackVisibility: true,
                child: CustomScrollView(
                  controller: _scrollController,
                  slivers: [
                    SliverToBoxAdapter(
                      child: _buildSafetyWarningBanner(appState, isDark),
                    ),
                    SliverToBoxAdapter(
                      child: isDangerousService
                          ? _buildProtectedServiceCard(appState, isDark)
                          : _buildManualInstructionsCard(appState, isDark),
                    ),
                    const SliverToBoxAdapter(child: SizedBox(height: 16)),
                    ..._buildTier1Slivers(
                      tieredAdvice[1]!,
                      appState,
                      isDark,
                      isDangerousService,
                    ),
                    ..._buildSecondaryTierSlivers(
                      tieredAdvice[2]!,
                      'Tier 2: Contextual Hardening (Medium Risk)',
                      Colors.orange,
                      appState,
                      isDark,
                    ),
                    ..._buildSecondaryTierSlivers(
                      tieredAdvice[3]!,
                      'Tier 3: Advanced Isolation (High Risk)',
                      Colors.redAccent,
                      appState,
                      isDark,
                    ),
                  ],
                ),
              ),
            ),
    );
  }

  /// Builds a pagination control bar for Quick Wins parameter lists.
  /// (CP-Comments: Docstring added for pagination bar control builder)
  Widget _buildPaginationBar(int totalItems, AppState appState) {
    final totalPages = (totalItems / _pageSize).ceil();
    if (totalPages <= 1) return const SizedBox.shrink();

    final currentPageDisplay = _tier1Page + 1;
    final startItem = _tier1Page * _pageSize + 1;
    final endItem = (startItem + _pageSize - 1).clamp(1, totalItems);

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Card(
        color: Theme.of(context).cardColor,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Page $currentPageDisplay of $totalPages (Showing $startItem-$endItem of $totalItems)',
                style: TextStyle(
                  fontSize: appState.fontSizeBase,
                  fontWeight: FontWeight.w600,
                ),
              ),
              Row(
                children: [
                  IconButton(
                    icon: const Icon(Icons.chevron_left),
                    tooltip: 'Previous Parameters',
                    onPressed: _tier1Page > 0
                        ? () {
                            setState(() {
                              _tier1Page--;
                            });
                          }
                        : null,
                  ),
                  IconButton(
                    icon: const Icon(Icons.chevron_right),
                    tooltip: 'Next Parameters',
                    onPressed: _tier1Page < totalPages - 1
                        ? () {
                            setState(() {
                              _tier1Page++;
                            });
                          }
                        : null,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTierHeader(String title, Color color, AppState appState) {
    return SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.only(bottom: 8, top: 16),
        child: Text(
          title,
          style: TextStyle(
            fontSize: appState.fontSizeBase + 4,
            fontWeight: FontWeight.bold,
            color: color,
          ),
        ),
      ),
    );
  }

  Widget _buildTierHeaderWithActions(
    String title,
    Color color,
    AppState appState, {
    required VoidCallback onAutoFix,
    required VoidCallback onRevert,
  }) {
    return SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.only(bottom: 8, top: 16),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(
              child: Text(
                title,
                style: TextStyle(
                  fontSize: appState.fontSizeBase + 4,
                  fontWeight: FontWeight.bold,
                  color: color,
                ),
              ),
            ),
            ElevatedButton.icon(
              onPressed: onAutoFix,
              icon: const Icon(Icons.auto_fix_high),
              label: Text(
                'Auto-Fix',
                style: TextStyle(fontSize: appState.fontSizeBase),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.green,
                foregroundColor: Colors.white,
              ),
            ),
            const SizedBox(width: 8),
            TextButton.icon(
              onPressed: onRevert,
              icon: const Icon(Icons.undo),
              label: Text(
                'Revert',
                style: TextStyle(fontSize: appState.fontSizeBase),
              ),
              style: TextButton.styleFrom(foregroundColor: Colors.redAccent),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAdviceCard(
    HardeningAdvice advice,
    AppState appState,
    bool isDark,
  ) {
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 6),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: isDark ? Colors.grey[800]! : Colors.grey[300]!),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Text(
                    advice.humanQuestion,
                    style: TextStyle(
                      fontSize: appState.fontSizeBase + 2,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.copy, size: 20),
                  tooltip: 'Copy Snippet',
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: advice.snippet));
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Copied snippet!')),
                    );
                  },
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              advice.humanAdvice,
              style: TextStyle(
                fontSize: appState.fontSizeBase,
                color: isDark ? Colors.grey[400] : Colors.grey[700],
              ),
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: isDark ? Colors.black : Colors.grey[200],
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.code,
                    size: 16,
                    color: isDark ? Colors.greenAccent : Colors.green,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    advice.snippet,
                    style: TextStyle(
                      fontFamily: 'monospace',
                      fontSize: appState.fontSizeBase,
                      color: isDark ? Colors.greenAccent : Colors.green,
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
}
