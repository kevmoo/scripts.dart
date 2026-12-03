import 'dart:convert';
import 'dart:io';

import 'package:checks/checks.dart';
import 'package:kevmoo_scripts/src/repo_align/actions_policies.dart';
import 'package:kevmoo_scripts/src/repo_align/canonical_templates.dart';
import 'package:kevmoo_scripts/src/repo_align/models.dart';
import 'package:kevmoo_scripts/src/repo_align/repo_align_runner.dart';
import 'package:kevmoo_scripts/src/repo_align/repo_align_scanner.dart';
import 'package:kevmoo_scripts/src/repo_align/workflow_matrix.dart';
import 'package:kevmoo_scripts/src/repos_config.dart';
import 'package:test/test.dart';

import 'test_helpers.dart';

const _workflowPath = '.github/workflows/autosubmit.yml';

void main() {
  test(
    'policyAllowsPullRequestTarget evaluates enforcement, paths, and rules',
    () {
      final canonical = autosubmitActionsPolicyPayload(_workflowPath);
      check(policyAllowsPullRequestTarget(canonical, _workflowPath)).isTrue;

      check(
        policyAllowsPullRequestTarget({
          ...canonical,
          'enforcement': 'disabled',
        }, _workflowPath),
      ).isFalse;
      check(
        policyAllowsPullRequestTarget({
          ...canonical,
          'enforcement': 'evaluate',
        }, _workflowPath),
      ).isFalse;

      check(
        policyAllowsPullRequestTarget({
          ...canonical,
          'conditions': {
            'workflow_path': {
              'include': ['.github/workflows/other.yml'],
              'exclude': const <String>[],
            },
          },
        }, _workflowPath),
      ).isFalse;

      check(
        policyAllowsPullRequestTarget({
          ...canonical,
          'conditions': {
            'workflow_path': {
              'include': ['~ALL'],
              'exclude': [_workflowPath],
            },
          },
        }, _workflowPath),
      ).isFalse;

      check(
        policyAllowsPullRequestTarget({
          'enforcement': 'active',
          'rules': canonical['rules'],
        }, _workflowPath),
      ).isTrue;
      check(
        policyAllowsPullRequestTarget({
          ...canonical,
          'conditions': {
            'workflow_path': {
              'include': ['.github/workflows/*.yml'],
              'exclude': const <String>[],
            },
          },
        }, _workflowPath),
      ).isTrue;

      check(
        policyAllowsPullRequestTarget({
          ...canonical,
          'rules': [
            {
              'type': 'restrict_action_events',
              'parameters': {
                'allowed_events': ['push', 'pull_request'],
              },
            },
          ],
        }, _workflowPath),
      ).isFalse;
    },
  );

  test(
    'inspectWorkflowContents detects pull_request_target autosubmit path',
    () {
      final prtInfo = inspectWorkflowContents({
        'autosubmit.yaml': canonicalAutosubmitWorkflow,
      });
      check(prtInfo.autosubmitPullRequestTargetPath)
          .equals('.github/workflows/autosubmit.yaml');

      final prOnlyInfo = inspectWorkflowContents({
        'autosubmit.yml':
            'name: Autosubmit\non:\n  pull_request:\n    types: [labeled]\n',
      });
      check(prOnlyInfo.hasAutosubmit).isTrue;
      check(prOnlyInfo.autosubmitPullRequestTargetPath).isNull;
    },
  );

  test(
    'checkAutosubmitActionsPolicyAsync resolves list, details, and errors',
    () async {
      final emptyResult = await checkAutosubmitActionsPolicyAsync(
        'owner',
        'repo',
        _workflowPath,
        runner: (_, _, {workingDirectory}) async => ProcessResult(
          0,
          0,
          jsonEncode({'total_count': 0, 'policies': const <Object>[]}),
          '',
        ),
      );
      check(emptyResult).equals(false);

      final apiError = await checkAutosubmitActionsPolicyAsync(
        'owner',
        'repo',
        _workflowPath,
        runner: (_, _, {workingDirectory}) async =>
            ProcessResult(0, 1, '', 'HTTP 403'),
      );
      check(apiError).isNull;

      final detailError = await checkAutosubmitActionsPolicyAsync(
        'owner',
        'repo',
        _workflowPath,
        runner: _detailErrorRunner,
      );
      check(detailError).isNull;

      final allowed = await checkAutosubmitActionsPolicyAsync(
        'owner',
        'repo',
        _workflowPath,
        runner: _activeDetailRunner,
      );
      check(allowed).equals(true);

      final blockedBySecondPolicy = await checkAutosubmitActionsPolicyAsync(
        'owner',
        'repo',
        _workflowPath,
        runner: (_, _, {workingDirectory}) async => ProcessResult(
          0,
          0,
          jsonEncode({
            'policies': [
              autosubmitActionsPolicyPayload(_workflowPath),
              {
                'enforcement': 'active',
                'conditions': {
                  'workflow_path': {
                    'include': ['~ALL'],
                    'exclude': const <String>[],
                  },
                },
                'rules': [
                  {
                    'type': 'restrict_action_events',
                    'parameters': {
                      'allowed_events': ['push', 'pull_request'],
                    },
                  },
                ],
              },
            ],
          }),
          '',
        ),
      );
      check(blockedBySecondPolicy).equals(false);
    },
  );

  test('scanPortfolioAsync populates policy state and skips private/archived repos', () async {
    final tempDir = Directory.systemTemp.createTempSync('repo_align_async_');
    addTearDown(() => tempDir.deleteSync(recursive: true));

    final queriedPolicyRepos = <String>[];
    final scanner = RepoAlignScanner(
      portfolioConfig: RepoAlignConfig(
        owner: 'sample-user',
        baseDir: tempDir.path,
        active: const ['pub_missing', 'pub_ok', 'priv_repo', 'arch_repo'],
        ignore: const [],
      ),
      asyncProcessRunner: (_, args, {workingDirectory}) async =>
          _asyncPortfolioRunner(args, queriedPolicyRepos),
    );

    final report = await scanner.scanPortfolioAsync();
    final byName = {for (final r in report.repos) r.name: r};

    check(queriedPolicyRepos).unorderedEquals(const ['pub_missing', 'pub_ok']);
    check(byName['pub_missing']!.hasAutosubmitActionsPolicy).isFalse;
    check(byName['pub_missing']!.toJson()['hasAutosubmitActionsPolicy'])
        .equals(false);
    check(byName['pub_ok']!.hasAutosubmitActionsPolicy).isTrue;
    check(byName['priv_repo']!.hasAutosubmitActionsPolicy).isTrue;
    check(byName['arch_repo']!.hasAutosubmitActionsPolicy).isTrue;
  });

  test('flags missing policy on public repos including agentSkills '
      'and skips private', () {
    final driftedPublic = _statusFixture(
      kind: RepoKind.agentSkills,
      isPrivate: false,
      hasAutosubmitActionsPolicy: false,
    );
    check(driftedPublic.missingAutosubmitActionsPolicy).isTrue;
    check(driftedPublic.issues).contains(
      'Missing GitHub Actions policy allowing pull_request_target for '
      '$_workflowPath',
    );

    final privateRepo = _statusFixture(
      kind: RepoKind.toolOrApp,
      isPrivate: true,
      hasAutosubmitActionsPolicy: false,
    );
    check(privateRepo.missingAutosubmitActionsPolicy).isFalse;
    check(privateRepo.issues).isEmpty;
  });

  test(
    'fix --github creates Actions event policy for missing public repo',
    () async {
      final tempDir = Directory.systemTemp.createTempSync('repo_align_pol_');
      addTearDown(() => tempDir.deleteSync(recursive: true));

      final postedRequests = <({String path, Map<String, dynamic> payload})>[];
      final runner = RepoAlignRunner(
        scanner: RepoAlignScanner(
          portfolioConfig: RepoAlignConfig(
            owner: 'sample-user',
            baseDir: tempDir.path,
            active: const ['demo_app'],
            ignore: const [],
          ),
          processRunner: (executable, args, {workingDirectory}) =>
              _fixPolicyRunner(args, postedRequests),
        ),
      );

      final dryOut = await capturePrints(
        () => runner.runFix(
          targetRepo: 'demo_app',
          fixGitHub: true,
          dryRun: true,
        ),
      );
      check(dryOut).any(.it()..contains('Would create Actions event policy'));
      check(postedRequests).isEmpty;

      final liveOut = await capturePrints(
        () => runner.runFix(targetRepo: 'demo_app', fixGitHub: true),
      );
      check(
        liveOut,
      ).any(.it()..contains('Created Actions event policy for $_workflowPath'));
      check(postedRequests).length.equals(1);
      check(postedRequests.single.path)
          .equals('repos/sample-user/demo_app/actions/policies');
      check(postedRequests.single.payload)
          .deepEquals(autosubmitActionsPolicyPayload(_workflowPath));
    },
  );
}

Future<ProcessResult> _detailErrorRunner(
  String _,
  List<String> args, {
  String? workingDirectory,
}) async {
  if (args.last.contains('per_page=100')) {
    return ProcessResult(
      0,
      0,
      jsonEncode({
        'policies': [
          {'id': 42, 'enforcement': 'active'},
        ],
      }),
      '',
    );
  }
  return ProcessResult(0, 1, '', 'HTTP 404');
}

Future<ProcessResult> _activeDetailRunner(
  String _,
  List<String> args, {
  String? workingDirectory,
}) async {
  if (args.last.contains('per_page=100')) {
    return ProcessResult(
      0,
      0,
      jsonEncode({
        'policies': [
          {'id': 41, 'enforcement': 'disabled'},
          {'id': 42, 'enforcement': 'active'},
        ],
      }),
      '',
    );
  }
  check(args.last).equals('repos/owner/repo/actions/policies/42');
  return ProcessResult(
    0,
    0,
    jsonEncode(autosubmitActionsPolicyPayload(_workflowPath)),
    '',
  );
}

ProcessResult _asyncPortfolioRunner(
  List<String> args,
  List<String> queriedPolicyRepos,
) {
  final endpoint = args.firstWhere(
    (a) => a.startsWith('repos/sample-user/'),
    orElse: () => '',
  );
  if (endpoint.contains('/actions/policies?per_page=100')) {
    final repoName = endpoint.split('/')[2];
    queriedPolicyRepos.add(repoName);
    final policies = repoName == 'pub_ok'
        ? [autosubmitActionsPolicyPayload(_workflowPath)]
        : const <Object>[];
    return ProcessResult(
      0,
      0,
      jsonEncode({'total_count': policies.length, 'policies': policies}),
      '',
    );
  }
  final query = args.firstWhere(
    (a) => a.startsWith('query='),
    orElse: () => '',
  );
  if (query.contains('repositoryOwner')) {
    return ProcessResult(
      0,
      0,
      jsonEncode({
        'data': {
          'repositoryOwner': {
            'repositories': {
              'pageInfo': {'hasNextPage': false, 'endCursor': null},
              'nodes': const <Object>[],
            },
          },
        },
      }),
      '',
    );
  }
  return ProcessResult(
    0,
    0,
    jsonEncode({
      'data': {
        'r0': _repoGraphQLNode('pub_missing'),
        'r1': _repoGraphQLNode('pub_ok'),
        'r2': _repoGraphQLNode('priv_repo', isPrivate: true),
        'r3': _repoGraphQLNode('arch_repo', isArchived: true),
      },
    }),
    '',
  );
}

Map<String, dynamic> _repoGraphQLNode(
  String name, {
  bool isPrivate = false,
  bool isArchived = false,
}) => {
  'name': name,
  'isArchived': isArchived,
  'isFork': false,
  'isPrivate': isPrivate,
  'autoMergeAllowed': true,
  'defaultBranchRef': {'name': 'main'},
  'autosubmitLabel': {'name': 'autosubmit'},
  'rulesets': {
    'nodes': [
      {
        'databaseId': 10,
        'name': 'default',
        'target': 'BRANCH',
        'enforcement': 'ACTIVE',
        'conditions': {
          'refName': {
            'include': ['~DEFAULT_BRANCH'],
            'exclude': const <String>[],
          },
        },
        'rules': {
          'nodes': [
            {
              'type': 'REQUIRED_STATUS_CHECKS',
              'parameters': {
                'requiredStatusChecks': [
                  {'context': 'markdown'},
                ],
              },
            },
          ],
        },
      },
    ],
  },
  'branchProtectionRules': {'nodes': const <Object>[]},
  'pubspec': {'text': 'name: $name\npublish_to: none\n'},
  'analysisOptions': {'text': canonicalAnalysisOptions},
  'prettierRc': {'__typename': 'Blob'},
  'prettierIgnore': null,
  'dependabotYml': {'text': canonicalDependabotConfig},
  'dependabotYaml': null,
  'apiTxt': null,
  'apiTest': null,
  'libDir': {'__typename': 'Tree'},
  'binDir': null,
  'workflows': {
    'entries': [
      {
        'name': 'autosubmit.yml',
        'object': {'text': canonicalAutosubmitWorkflow},
      },
      {
        'name': 'markdown.yml',
        'object': {'text': canonicalMarkdownWorkflow},
      },
    ],
  },
  'skills': null,
  'packages': null,
};

ProcessResult _fixPolicyRunner(
  List<String> args,
  List<({String path, Map<String, dynamic> payload})> postedRequests,
) {
  if (args.contains('POST')) {
    final inputIdx = args.indexOf('--input');
    final body = File(args[inputIdx + 1]).readAsStringSync();
    final endpoint = args.firstWhere((a) => a.startsWith('repos/'));
    postedRequests.add((
      path: endpoint,
      payload: jsonDecode(body) as Map<String, dynamic>,
    ));
    return ProcessResult(0, 0, jsonEncode({'id': 999}), '');
  }
  if (args.any((a) => a.contains('/actions/policies'))) {
    return ProcessResult(
      0,
      0,
      jsonEncode({'total_count': 0, 'policies': const <Object>[]}),
      '',
    );
  }
  return ProcessResult(
    0,
    0,
    jsonEncode({
      'data': {'r0': _repoGraphQLNode('demo_app')},
    }),
    '',
  );
}

RepoAlignmentStatus _statusFixture({
  required RepoKind kind,
  required bool isPrivate,
  required bool hasAutosubmitActionsPolicy,
}) => RepoAlignmentStatus(
  name: 'sample_repo',
  path: '/tmp/sample_repo',
  kind: kind,
  isArchived: false,
  isFork: false,
  isPrivate: isPrivate,
  defaultBranch: 'main',
  hasPubspec: kind != RepoKind.agentSkills,
  sdkConstraint: kind == RepoKind.agentSkills ? null : '^3.0.0',
  packageNames: kind == RepoKind.agentSkills ? const [] : const ['sample_repo'],
  hasAnalysisOptions: kind != RepoKind.agentSkills,
  analysisInclude: kind == RepoKind.agentSkills
      ? null
      : 'package:dart_flutter_team_lints/analysis_options.yaml',
  strictCasts: kind != RepoKind.agentSkills,
  strictInference: kind != RepoKind.agentSkills,
  strictRawTypes: kind != RepoKind.agentSkills,
  customLints: const [],
  workflowFiles: const ['autosubmit.yml', 'markdown.yml'],
  hasCi: false,
  hasLowerBound: true,
  hasCogComp: true,
  hasAutosubmit: true,
  autosubmitPullRequestTargetPath: _workflowPath,
  hasDependabot: true,
  hasPublish: false,
  hasPrettierRc: true,
  hasMarkdownWorkflow: true,
  autoMergeAllowed: true,
  hasAutosubmitActionsPolicy: hasAutosubmitActionsPolicy,
  hasRulesetOrProtection: true,
  requiredChecks: const ['markdown'],
  defaultBranchRulesetId: '123',
  defaultBranchRequiredChecks: const ['markdown'],
);
