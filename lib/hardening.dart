// Copyright (C) 2026 Chuck Talk <chuck@nordheim.online>
// This file is part of SysdSafe.
//
// SysdSafe is free software: you can redistribute it and/or modify
// it under the terms of the GNU Affero General Public License as
// published by the Free Software Foundation, version 3.
//
// SysdSafe is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY. See the GNU AGPL v3 for details.

import 'package:sysdsafe/engine/recommendations.dart';

/// Pure helpers for the privileged-hardening path. Kept free of Flutter and
/// I/O so they can be unit-tested directly.
///
/// KEEP IN SYNC with linux/packaging/sysdsafe-helper: [protectedUnitPatterns]
/// must equal the helper's PROTECTED_UNITS and [tier1AllowedLines] its
/// ALLOWED_LINES. test/hardening_test.dart fails if they drift.
class Hardening {
  static const String _serviceSuffix = '.service';

  /// Characters systemd allows in unit names (systemd.unit(5)), including the
  /// backslash used by `systemd-escape`.
  static final RegExp _unitChars = RegExp(r'^[A-Za-z0-9:_.@\\-]+$');

  /// Validates a systemd service name before it is used to build a privileged
  /// file path or passed to systemctl.
  ///
  /// Accepts only `<name>.service` made of systemd's unit-name characters.
  /// Rejects empty names, path separators, parent references and names that
  /// start with `-` (which a command could read as an option).
  static bool isSafeServiceName(String name) {
    if (name.isEmpty || name.length > 255) return false;
    if (name.contains('/') || name.contains('..')) return false;
    if (name.startsWith('-')) return false;
    if (!name.endsWith(_serviceSuffix) || name == _serviceSuffix) return false;
    return _unitChars.hasMatch(name);
  }

  /// Services where even Tier 1 settings can lock people out or break the
  /// system, so auto-fix is never offered. Glob patterns (`*` = any text)
  /// matched against the unit name WITHOUT its `.service` suffix.
  static const List<String> protectedUnitPatterns = [
    'user@*',
    'user-runtime-dir@*',
    '*greeter*',
    'getty@*',
    'serial-getty@*',
    'autovt@*',
    'container-getty@*',
    'console-getty',
    'ssh',
    'sshd',
    'sshd@*',
    'systemd-*',
    'dbus',
    'dbus-broker',
    'polkit',
    'display-manager',
    'gdm',
    'gdm3',
    'sddm',
    'lightdm',
    'lxdm',
    'xdm',
    'accounts-daemon',
    'NetworkManager',
    'networking',
    'wpa_supplicant',
    'cron',
    'crond',
    'anacron',
    'atd',
    'docker',
    'containerd',
    'podman',
    'libvirtd',
    'snapd',
    'cups*',
    'com.system76.*',
    '*updater*',
    'unattended-upgrades',
    'udisks2*',
    'dm-event*',
    'lvm2-*',
    'vbox*',
    'nvidia*',
    'acpid*',
    'smartmontools*',
    'alsa-state*',
    'fail2ban*',
    'crowdsec*',
    'plymouth*',
    'dmesg*',
    'tpm-udev*',
    'rc-local*',
    'com.ubuntu.SoftwareProperties*',
    '*software-properties*',
    'net.ibh.NeedRestart*',
    '*needrestart*',
    'org.pop_os.transition_system*',
    '*transition_system*',
    '*pop-transition*',
    'networkd-dispatcher*',
    'nxserver*',
    'nxnode*',
    'nxd*',
    'postfix*',
    'preload*',
    'webmin*',
    'whoopsie*',
    'apport*',
    'rescue',
    'emergency',
  ];

  /// The only drop-in lines the auto-fix may write (besides `[Service]`).
  /// Must match the Tier 1 snippets in [RecommendationEngine].
  static const List<String> tier1AllowedLines = [
    'NoNewPrivileges=yes',
    'ProtectKernelTunables=yes',
    'ProtectControlGroups=yes',
    'ProtectKernelLogs=yes',
    'RestrictRealtime=yes',
  ];

  static const List<({List<String> patterns, String reason})> _protectionReasonRules = [
    (
      patterns: ['ssh*'],
      reason:
          'OpenSSH server handles remote user sessions. Setting NoNewPrivileges causes sudo and privilege escalation to fail for all SSH users, permanently locking you out of remote administration.',
    ),
    (
      patterns: ['*greeter*', 'display-manager', 'gdm*', 'sddm*', 'lightdm*', 'lxdm*', 'xdm*'],
      reason:
          'Display managers and greeters manage graphical user login sessions. Sandboxing prevents PAM authentication and session initialization, preventing you from logging into your desktop.',
    ),
    (
      patterns: ['getty*', 'console-getty', 'serial-getty*', 'autovt*', 'container-getty*'],
      reason:
          'Virtual console (TTY) login service. Setting NoNewPrivileges breaks sudo on text consoles, eliminating your emergency recovery fallback if the graphical desktop fails.',
    ),
    (
      patterns: ['cron*', 'anacron', 'atd'],
      reason:
          'System task schedulers execute jobs for multiple users. NoNewPrivileges breaks cron tasks that require elevated privileges or setuid binaries.',
    ),
    (
      patterns: ['cups*'],
      reason:
          'Printing infrastructure. CUPS printer filters and backends must switch credentials between root and the lp group to access USB and network printer ports. Sandboxing causes print spoolers to fail with "Backend failed" and breaks desktop printing system-wide.',
    ),
    (
      patterns: ['com.system76.Scheduler*'],
      reason:
          'System76 Scheduler dynamically tunes kernel CFS parameters and real-time audio/application priorities. Restricting kernel tunables or realtime scheduling causes daemon crashes, audio dropouts, and CPU starvation.',
    ),
    (
      patterns: ['com.system76.PowerDaemon*'],
      reason:
          'System76 Power Daemon controls CPU energy performance profiles, charging thresholds, and fan curves. Restricting kernel tunables prevents switching between Battery Life, Balanced, and High Performance power modes.',
    ),
    (
      patterns: ['com.system76.SystemUpdater*', '*updater*', 'unattended-upgrades'],
      reason:
          'Package and OS update managers execute dpkg and system maintainer scripts requiring root and setuid execution. Sandboxing package managers risks leaving the package database locked and the system in an unbootable, half-updated state.',
    ),
    (
      patterns: ['udisks2*'],
      reason:
          'Storage daemon for disk mounting, partition management, and LUKS encryption unlocking. Sandboxing blocks raw block device access and host filesystem mounting, disabling USB flash drive and external drive access in file managers.',
    ),
    (
      patterns: ['dm-event*', 'lvm2-*'],
      reason:
          'Device-mapper and LVM2 volume monitoring daemons. Sandboxing prevents monitoring thin-pool overflow events, risking catastrophic storage freeze and data loss.',
    ),
    (
      patterns: ['vbox*'],
      reason:
          'VirtualBox hypervisor driver and guest services. Requires direct access to kernel module character devices (/dev/vboxdrv*). Sandboxing prevents all virtual machines from starting.',
    ),
    (
      patterns: ['nvidia*'],
      reason:
          'NVIDIA GPU driver persistence daemon. Sandboxing breaks access to GPU device nodes (/dev/nvidia*) and halts CUDA/graphics acceleration.',
    ),
    (
      patterns: ['containerd*', 'docker*', 'podman*', 'libvirtd*'],
      reason:
          'Container and virtualization runtimes manage cgroups for isolated workloads. ProtectControlGroups prevents creating and managing container resource limits.',
    ),
    (
      patterns: ['systemd-*'],
      reason:
          'Core systemd system infrastructure. Custom sandboxing overrides conflict with internal systemd policies and can prevent system boot or login.',
    ),
    (
      patterns: ['dbus*', 'polkit*'],
      reason:
          'Core system D-Bus messaging and PolicyKit authorization. Sandboxing breaks inter-process communication and privilege elevation dialogs desktop-wide.',
    ),
    (
      patterns: ['NetworkManager*', 'networking*', 'wpa_supplicant*'],
      reason:
          'Core network management stack. Sandboxing cuts network interfaces, Wi-Fi connections, and DNS resolution.',
    ),
    (
      patterns: ['acpid*'],
      reason:
          'ACPI event daemon. Sandboxing prevents power button, laptop lid close, and AC adapter event scripts from executing.',
    ),
    (
      patterns: ['smartmontools*'],
      reason:
          'SMART hard drive health monitoring daemon. Requires raw ATA/NVMe ioctl device access to detect failing storage drives.',
    ),
    (
      patterns: ['alsa-state*'],
      reason:
          'Sound card state daemon. Sandboxing disrupts saving and restoring hardware audio mixer and volume levels.',
    ),
    (
      patterns: ['fail2ban*', 'crowdsec*'],
      reason:
          'Intrusion prevention service. Modifying kernel tunables or raw sockets can disrupt dynamic firewall packet filtering rules.',
    ),
    (
      patterns: ['dmesg*', 'plymouth*', 'tpm-udev*'],
      reason:
          'Early boot hardware and logging initialization. Sandboxing disrupts boot splash screen, disk encryption password prompts, and kernel ring buffer extraction.',
    ),
    (
      patterns: ['user@*', 'user-runtime-dir@*'],
      reason:
          'User session broker service. Sandboxing user runtime units breaks desktop environment initialization and all user applications.',
    ),
    (
      patterns: ['com.ubuntu.SoftwareProperties*', '*software-properties*'],
      reason:
          'Software and repository management backend. Sandboxing breaks APT keyring updates, PPA additions, and PolicyKit elevation, which can corrupt package management and prevent critical security patches.',
    ),
    (
      patterns: ['net.ibh.NeedRestart*', '*needrestart*'],
      reason:
          'Library and daemon restart monitor. Inspects process memory maps in /proc to detect outdated shared libraries after package updates. Sandboxing blinds needrestart to running processes, leaving unpatched security vulnerabilities active.',
    ),
    (
      patterns: ['org.pop_os.transition_system*', '*transition_system*', '*pop-transition*'],
      reason:
          'Operating system release and migration manager. Manages distribution upgrades and recovery partition syncs. Sandboxing causes mid-upgrade failures that can leave the system unbootable or lock you out of the desktop shell upon reboot.',
    ),
    (
      patterns: ['networkd-dispatcher*'],
      reason:
          'Network state change hook dispatcher. Executes routing, firewall, and DNS hook scripts in /etc/networkd-dispatcher/. Sandboxing causes child hook scripts to inherit NoNewPrivileges, breaking sudo/setuid commands and risking total network connectivity loss upon reboot.',
    ),
    (
      patterns: ['nxserver*', 'nxnode*', 'nxd*'],
      reason:
          'NoMachine remote desktop server. Spawns session helpers with realtime priority and setuid user transitions. Setting RestrictRealtime crashes remote sessions, and NoNewPrivileges terminates remote graphical administration, causing immediate remote lockout.',
    ),
    (
      patterns: ['postfix*'],
      reason:
          'Postfix Mail Transport Agent. Uses setgid maildrop binaries (postdrop, postqueue) to place messages in the mail queue. NoNewPrivileges breaks setgid execution, causing all local mail and critical administrative monitoring alerts (cron, smartd, fail2ban) to fail.',
    ),
    (
      patterns: ['preload*'],
      reason:
          'Adaptive readahead daemon. SysV-generated service that profiles memory mappings in /proc to prefetch binaries. Sandboxing conflicts with SysV init wrappers and blocks memory profiling.',
    ),
    (
      patterns: ['webmin*'],
      reason:
          'Webmin web-based system administration console. Manages user accounts, storage, firewalls, and packages. Sandboxing breaks PAM authentication and system configuration changes, permanently locking administrators out of the web interface.',
    ),
    (
      patterns: ['whoopsie*', 'apport*'],
      reason:
          'System crash report submission daemon. Reads restricted crash logs and minidumps in /var/crash/ with lock synchronization. Sandboxing disrupts system diagnostic and crash telemetry pipelines.',
    ),
    (
      patterns: ['rescue*', 'emergency*'],
      reason:
          'Emergency disaster recovery shell. Must maintain unrestricted system privileges to allow recovery of broken installations.',
    ),
  ];

  static String _stripServiceSuffix(String serviceName) {
    return serviceName.endsWith(_serviceSuffix)
        ? serviceName.substring(0, serviceName.length - _serviceSuffix.length)
        : serviceName;
  }

  static bool _globMatch(String pattern, String text) {
    final regex = RegExp(
      '^${pattern.split('*').map(RegExp.escape).join('.*')}\$',
    );
    return regex.hasMatch(text);
  }

  /// True when auto-fix must not be offered for [serviceName].
  static bool isProtectedService(String serviceName) {
    final stem = _stripServiceSuffix(serviceName);
    return protectedUnitPatterns.any((p) => _globMatch(p, stem));
  }

  /// Returns the specific technical safety reason why [serviceName] is protected
  /// from modification under the "First Do No Harm" principle.
  static String getProtectionReason(String serviceName) {
    final stem = _stripServiceSuffix(serviceName);
    for (final rule in _protectionReasonRules) {
      if (rule.patterns.any((pattern) => _globMatch(pattern, stem))) {
        return rule.reason;
      }
    }
    return 'This is a protected system service. Modifying its security directives under Tier 1 sandboxing carries a high risk of breaking critical system operations, disabling essential services, or causing authentication lockout.';
  }

  /// Builds the systemd drop-in override body from the selected advice.
  ///
  /// Uses REAL newlines (not literal `\n`) so the content can be written
  /// byte-for-byte with `printf '%s'`.
  static String buildDropInContent(List<HardeningAdvice> advice) {
    final buffer = StringBuffer('[Service]\n');
    for (final item in advice) {
      buffer.writeln(item.snippet);
    }
    return buffer.toString();
  }

  /// True when every line of [content] is `[Service]`, blank, or one of
  /// [tier1AllowedLines] — the same check the root helper enforces.
  static bool isAllowedTier1Content(String content) {
    for (final line in content.split('\n')) {
      if (line.isEmpty || line == '[Service]') continue;
      if (!tier1AllowedLines.contains(line)) return false;
    }
    return true;
  }
}
