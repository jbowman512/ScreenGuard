import 'package:flutter/material.dart';
import 'package:screenguard/services/lockout_window.dart';

const Map<String, String> _ruleLabels = {
  'domain_block': 'Blocked domain',
  'pornstar_exact': 'Matched pornstar name',
  'pornstar_fuzzy': 'Matched pornstar name (close match)',
  'category_explicit': 'Explicit content',
  'category_nudity_person': 'Nudity content',
  'category_sexual_person': 'Sexual content',
  'category_nudity_sexual': 'Sexual content',
};

String _readableRule(String rule) => _ruleLabels[rule] ?? 'Content filter';

/// Kiosk overlay shown when the Content Filter blocks a site or search.
///
/// Deliberately has no "add time" escape hatch and no close-app action:
/// the only ways out are navigating away in the browser (the daemon stops
/// relaunching when the title stops matching) or the dashboard.
class SiteBlockedScreen extends StatelessWidget {
  final String label;
  final String rule;

  const SiteBlockedScreen({
    super.key,
    required this.label,
    required this.rule,
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 540),
          child: Card(
            elevation: 2,
            margin: const EdgeInsets.all(24),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
            ),
            child: Padding(
              padding: const EdgeInsets.all(32),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 72,
                    height: 72,
                    decoration: BoxDecoration(
                      color: Colors.red.withValues(alpha: 0.12),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.gps_off_rounded,
                      size: 40,
                      color: Colors.red,
                    ),
                  ),
                  const SizedBox(height: 20),
                  Text(
                    'Site Blocked',
                    style: Theme.of(context)
                        .textTheme
                        .headlineMedium
                        ?.copyWith(fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'ScreenGuard blocked $label.',
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 16, color: Colors.grey),
                  ),
                  const SizedBox(height: 12),
                  Chip(
                    avatar: const Icon(Icons.rule_rounded, size: 16),
                    label: Text(_readableRule(rule)),
                    backgroundColor:
                        Theme.of(context).dividerColor.withValues(alpha: 0.08),
                  ),
                  const SizedBox(height: 28),
                  SizedBox(
                    width: double.infinity,
                    child: TextButton.icon(
                      onPressed: LockoutWindow.toDashboard,
                      icon: const Icon(Icons.dashboard_rounded),
                      label: const Text('Back to Dashboard'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
