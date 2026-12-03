import 'dart:convert';
import 'dart:io';

import '../process_utils.dart';
import '../shared/graphql_utils.dart';

/// Canonical GitHub Actions policy name created for `autosubmit.yml`.
const autosubmitActionsPolicyName = 'Allow pull_request_target for autosubmit';

/// Builds the `POST /repos/{owner}/{repo}/actions/policies` payload that
/// permits `pull_request_target` exclusively for [workflowPath].
Map<String, dynamic> autosubmitActionsPolicyPayload(String workflowPath) => {
  'name': autosubmitActionsPolicyName,
  'enforcement': 'active',
  'conditions': {
    'workflow_path': {
      'include': [workflowPath],
      'exclude': const <String>[],
    },
  },
  'rules': [
    {
      'type': 'restrict_action_events',
      'parameters': {
        'allowed_events': const ['pull_request_target'],
      },
    },
  ],
};

/// Whether a detailed GitHub Actions [policy] actively permits
/// `pull_request_target` for [workflowPath].
bool policyAllowsPullRequestTarget(
  Map<String, dynamic> policy,
  String workflowPath,
) => _evaluatePolicy(policy, workflowPath) == true;

/// Evaluates how [policy] affects `pull_request_target` for [workflowPath]:
/// - `true`: active, targets [workflowPath], and allows `pull_request_target`.
/// - `false`: active, targets [workflowPath], and restricts events without
///   allowing `pull_request_target`.
/// - `null`: inactive, targets other workflows, or declares no event rules.
bool? _evaluatePolicy(Map<String, dynamic> policy, String workflowPath) {
  if (!_isActivePolicy(policy) ||
      !_workflowPathMatchesConditions(policy['conditions'], workflowPath)) {
    return null;
  }
  return _evaluateEventRules(policy['rules']);
}

bool _isActivePolicy(Map<String, dynamic> policy) =>
    policy['enforcement']?.toString().toLowerCase() == 'active';

bool _workflowPathMatchesConditions(Object? conditions, String workflowPath) {
  if (conditions is! Map<String, dynamic>) return true;
  final workflowPathCond = conditions['workflow_path'];
  if (workflowPathCond is! Map<String, dynamic>) return true;

  final exclude = workflowPathCond['exclude'] as List<dynamic>? ?? const [];
  if (exclude.any((p) => _matchesWorkflowPattern(workflowPath, p.toString()))) {
    return false;
  }

  final include = workflowPathCond['include'] as List<dynamic>? ?? const [];
  if (include.isEmpty) return false;
  return include.any(
    (p) => _matchesWorkflowPattern(workflowPath, p.toString()),
  );
}

bool _matchesWorkflowPattern(String workflowPath, String pattern) {
  if (pattern == '~ALL' || pattern == workflowPath) return true;
  if (!pattern.contains('*')) return false;
  final escaped = RegExp.escape(pattern).replaceAll(r'\*', '.*');
  return RegExp('^$escaped\$').hasMatch(workflowPath);
}

bool? _evaluateEventRules(Object? rules) {
  if (rules is! List<dynamic>) return null;
  var sawEventRule = false;
  for (final rule in rules.whereType<Map<String, dynamic>>()) {
    if (rule['type']?.toString().toLowerCase() != 'restrict_action_events') {
      continue;
    }
    final params = rule['parameters'];
    if (params is! Map<String, dynamic>) continue;
    final allowed = params['allowed_events'];
    if (allowed is! List) continue;
    sawEventRule = true;
    if (!allowed.contains('pull_request_target')) return false;
  }
  return sawEventRule ? true : null;
}

/// Checks whether [owner]/[repo] has an active GitHub Actions event policy
/// allowing `pull_request_target` for [workflowPath] without a conflicting
/// active event policy blocking it.
///
/// Returns `null` when the GitHub API query fails so callers avoid reporting
/// false drift on transient errors.
Future<bool?> checkAutosubmitActionsPolicyAsync(
  String owner,
  String repo,
  String workflowPath, {
  ProcessRunner runner = defaultProcessRunner,
}) async {
  final listRes = await runGhWithRetry(runner, [
    'api',
    'repos/$owner/$repo/actions/policies?per_page=100',
  ]);
  final activeSummaries = _parseActivePolicySummaries(listRes);
  if (activeSummaries == null) return null;

  var hadDetailError = false;
  var allowed = false;
  for (final summary in activeSummaries) {
    final detail = summary.containsKey('rules')
        ? summary
        : await _fetchPolicyDetailAsync(owner, repo, summary['id'], runner);
    if (detail == null) {
      hadDetailError = true;
      continue;
    }
    final verdict = _evaluatePolicy(detail, workflowPath);
    if (verdict == false) return false;
    if (verdict == true) allowed = true;
  }
  return hadDetailError ? null : allowed;
}

/// Synchronous counterpart to [checkAutosubmitActionsPolicyAsync].
bool? checkAutosubmitActionsPolicy(
  String owner,
  String repo,
  String workflowPath, {
  SyncProcessRunner runner = defaultSyncProcessRunner,
}) {
  final listRes = runGhWithRetrySync(runner, [
    'api',
    'repos/$owner/$repo/actions/policies?per_page=100',
  ]);
  final activeSummaries = _parseActivePolicySummaries(listRes);
  if (activeSummaries == null) return null;

  var hadDetailError = false;
  var allowed = false;
  for (final summary in activeSummaries) {
    final detail = summary.containsKey('rules')
        ? summary
        : _fetchPolicyDetailSync(owner, repo, summary['id'], runner);
    if (detail == null) {
      hadDetailError = true;
      continue;
    }
    final verdict = _evaluatePolicy(detail, workflowPath);
    if (verdict == false) return false;
    if (verdict == true) allowed = true;
  }
  return hadDetailError ? null : allowed;
}

List<Map<String, dynamic>>? _parseActivePolicySummaries(ProcessResult res) {
  final decoded = _decodeJsonMap(res);
  final policies = decoded?['policies'];
  if (policies is! List<dynamic>) return null;
  return policies
      .whereType<Map<String, dynamic>>()
      .where(_isActivePolicy)
      .toList();
}

Future<Map<String, dynamic>?> _fetchPolicyDetailAsync(
  String owner,
  String repo,
  Object? policyId,
  ProcessRunner runner,
) async {
  if (policyId == null) return null;
  final res = await runGhWithRetry(runner, [
    'api',
    'repos/$owner/$repo/actions/policies/$policyId',
  ]);
  return _decodeJsonMap(res);
}

Map<String, dynamic>? _fetchPolicyDetailSync(
  String owner,
  String repo,
  Object? policyId,
  SyncProcessRunner runner,
) {
  if (policyId == null) return null;
  final res = runGhWithRetrySync(runner, [
    'api',
    'repos/$owner/$repo/actions/policies/$policyId',
  ]);
  return _decodeJsonMap(res);
}

Map<String, dynamic>? _decodeJsonMap(ProcessResult res) {
  if (res.exitCode != 0) return null;
  try {
    final decoded = jsonDecode(res.stdout.toString());
    return decoded is Map<String, dynamic> ? decoded : null;
  } catch (_) {
    return null;
  }
}
