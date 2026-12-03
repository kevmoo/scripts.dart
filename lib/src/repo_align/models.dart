import 'canonical_templates.dart';

/// Classification of a personal GitHub repository.
enum RepoKind {
  publishedPackage,
  monorepoWorkspace,
  toolOrApp,
  agentSkills,
  experimentalOrPrototype,
  legacyOrIgnored,
}

/// Combined result of a portfolio alignment scan, pairing evaluated
/// [repos] with any non-fork, non-archived remote repositories not yet listed
/// in `repos.yaml` ([unclassifiedRepos]).
final class RepoAlignScanReport {
  final List<RepoAlignmentStatus> repos;
  final List<String> unclassifiedRepos;

  const new({required this.repos, this.unclassifiedRepos = const []});
}

/// Information about a discovered repository's alignment status.
class RepoAlignmentStatus {
  final String name;
  final String path;
  final RepoKind kind;
  final bool isArchived;
  final bool isFork;
  final bool isPrivate;
  final String defaultBranch;

  // Pubspec & Dart
  final bool hasPubspec;
  final String? sdkConstraint;
  final List<String> packageNames;

  // api_summary
  final bool hasPublishToNone;
  final bool hasApiSummaryDevDep;
  final bool hasApiTxt;
  final bool hasApiTest;

  // analysis_options.yaml
  final bool hasAnalysisOptions;
  final String? analysisInclude;
  final bool strictCasts;
  final bool strictInference;
  final bool strictRawTypes;
  final List<String> customLints;

  // CI Workflows
  final List<String> workflowFiles;
  final bool hasCi;
  final bool hasLowerBound;
  final bool hasCogComp;
  final bool hasAutosubmit;
  final String? autosubmitPullRequestTargetPath;
  final bool hasDependabot;
  final bool hasCanonicalDependabot;
  final bool hasDeprecatedAnalyticaRef;
  final bool hasNarrowWorkflowsPathFilter;
  final bool hasPublish;
  final bool hasHealth;
  final bool hasPostSummaries;
  final List<String> expectedCiCheckPrefixes;

  // Markdown standardization
  final bool hasPrettierRc;
  final bool hasMarkdownWorkflow;
  final bool hasPrettierIgnore;
  final List<String> spotDriftIssues;

  // package:snippets validation
  /// Whether any markdown file carries a fence whose info string contains
  /// `@example`.
  final bool hasExampleFences;
  final bool hasExamplesWorkflow;
  final bool hasCanonicalExamplesWorkflow;

  // GitHub Remote Configuration
  final bool autoMergeAllowed;
  final bool hasAutosubmitLabel;
  final bool hasAutosubmitActionsPolicy;
  final bool hasRulesetOrProtection;

  /// Every required context, unioned across all rulesets.
  final List<String> requiredChecks;

  /// The ruleset that actually governs [defaultBranch], or `null` for legacy
  /// branch protection (which cannot be written to).
  final String? defaultBranchRulesetId;

  /// The contexts required by the default-branch ruleset alone. A context
  /// present only in some *other* ruleset does not gate the default branch.
  final List<String> defaultBranchRequiredChecks;

  new({
    required this.name,
    required this.path,
    required this.kind,
    required this.isArchived,
    required this.isFork,
    required this.isPrivate,
    required this.defaultBranch,
    required this.hasPubspec,
    required this.sdkConstraint,
    required this.packageNames,
    this.hasPublishToNone = false,
    this.hasApiSummaryDevDep = true,
    this.hasApiTxt = true,
    this.hasApiTest = true,
    required this.hasAnalysisOptions,
    required this.analysisInclude,
    required this.strictCasts,
    required this.strictInference,
    required this.strictRawTypes,
    required this.customLints,
    required this.workflowFiles,
    required this.hasCi,
    required this.hasLowerBound,
    required this.hasCogComp,
    required this.hasAutosubmit,
    this.autosubmitPullRequestTargetPath,
    required this.hasDependabot,
    this.hasCanonicalDependabot = true,
    this.hasDeprecatedAnalyticaRef = false,
    this.hasNarrowWorkflowsPathFilter = false,
    required this.hasPublish,
    this.hasHealth = false,
    this.hasPostSummaries = false,
    this.expectedCiCheckPrefixes = const [],
    this.hasPrettierRc = false,
    this.hasMarkdownWorkflow = false,
    this.hasPrettierIgnore = false,
    this.spotDriftIssues = const [],
    this.hasExampleFences = false,
    this.hasExamplesWorkflow = false,
    this.hasCanonicalExamplesWorkflow = true,
    required this.autoMergeAllowed,
    this.hasAutosubmitLabel = true,
    this.hasAutosubmitActionsPolicy = true,
    required this.hasRulesetOrProtection,
    required this.requiredChecks,
    this.defaultBranchRulesetId,
    this.defaultBranchRequiredChecks = const [],
  });

  /// Check if the repo has full strict mode enabled.
  bool get hasFullStrictMode =>
      strictCasts && strictInference && strictRawTypes;

  /// Returns a list of identified alignment gaps/issues.
  List<String> get issues {
    if (kind == RepoKind.legacyOrIgnored || isArchived) return const [];

    final result = <String>[];
    _checkDartIssues(result);
    _checkApiSummaryIssues(result);
    _checkCiIssues(result);
    _checkMarkdownIssues(result);
    _checkExamplesIssues(result);
    _checkGitHubIssues(result);
    return result;
  }

  /// Dart lint standards apply to any repo carrying a `pubspec.yaml`,
  /// including [RepoKind.agentSkills] -- skills workspaces carry real Dart
  /// tooling under `tool/`, and a root `analysis_options.yaml` governs every
  /// workspace member.
  void _checkDartIssues(List<String> result) {
    if (!hasPubspec) return;

    if (!hasAnalysisOptions) {
      result.add('Missing analysis_options.yaml');
      return;
    }

    if (analysisInclude !=
        'package:dart_flutter_team_lints/analysis_options.yaml') {
      result.add('Non-canonical include: $analysisInclude');
    }

    if (!hasFullStrictMode) {
      final missing = <String>[
        if (!strictCasts) 'strict-casts',
        if (!strictInference) 'strict-inference',
        if (!strictRawTypes) 'strict-raw-types',
      ];
      result.add('Incomplete strict mode (missing: ${missing.join(', ')})');
    }
  }

  void _checkApiSummaryIssues(List<String> result) {
    if (!requiresApiSummary) return;
    if (!hasApiSummaryDevDep) {
      result.add('Missing api_summary dev_dependency');
    }
    if (!hasApiTxt) {
      result.add('Missing api.txt');
    }
    if (!hasApiTest) {
      result.add('Missing test/api_test.dart');
    }
  }

  /// Whether this repository has published packages that require `api.txt` and
  /// `test/api_test.dart` via `package:api_summary`.
  bool get requiresApiSummary =>
      hasPubspec &&
      !hasPublishToNone &&
      (kind == RepoKind.publishedPackage || kind == RepoKind.monorepoWorkspace);

  /// Whether this repository has published packages that require
  /// `lower_bound.yml`.
  bool get requiresLowerBound => requiresApiSummary;

  /// Whether this repository kind requires standard Dart CI workflows
  /// (`complexity.yml` and `autosubmit.yml`).
  bool get requiresStandardCiWorkflows =>
      kind == RepoKind.publishedPackage ||
      kind == RepoKind.monorepoWorkspace ||
      kind == RepoKind.toolOrApp;

  /// Whether this repository requires `.github/dependabot.yml`.
  ///
  /// Applies universally to standard CI repos, `agentSkills`, and any active
  /// repository carrying `.github/workflows/`.
  bool get requiresDependabot =>
      requiresStandardCiWorkflows ||
      kind == RepoKind.agentSkills ||
      workflowFiles.isNotEmpty;

  void _checkCiIssues(List<String> result) {
    _checkDependabotAndWorkflowHygiene(result);
    if (!requiresStandardCiWorkflows) return;
    if (requiresLowerBound && !hasLowerBound) {
      result.add('Missing lower_bound.yml');
    }
    if (!hasCogComp) result.add('Missing complexity.yml');
    if (!hasAutosubmit) result.add('Missing autosubmit.yml');
  }

  void _checkDependabotAndWorkflowHygiene(List<String> result) {
    if (requiresDependabot && !hasDependabot) {
      result.add('Missing .github/dependabot.yml');
    } else if (hasDependabot && !hasCanonicalDependabot) {
      result.add(
        'Non-canonical .github/dependabot.yml '
        '(missing grouped github-actions or autosubmit label)',
      );
    }
    if (hasDeprecatedAnalyticaRef) {
      result.add(
        'Deprecated root action uses: kevmoo/analytica.dart@... '
        '(use packages/cognitive_complexity or kevmoo/lower_bound.dart)',
      );
    }
    if (hasNarrowWorkflowsPathFilter) {
      result.add(
        'Narrow .github/workflows/** path filter in workflow '
        '(use .github/** so dependabot PRs trigger checks)',
      );
    }
  }

  /// Markdown standardization applies to *every* repo kind, including
  /// [RepoKind.agentSkills] -- skills repos are the most markdown-heavy of all,
  /// and they do carry branch rulesets.
  void _checkMarkdownIssues(List<String> result) {
    if (!hasPrettierRc) result.add('Missing .prettierrc.json');
    if (!hasMarkdownWorkflow) result.add('Missing markdown.yml');

    // `.prettierignore` was deliberately removed from every repo as
    // speculative noise; its reappearance is a regression, not a gap.
    if (hasPrettierIgnore) {
      result.add('Stray .prettierignore (should not exist)');
    }

    // A markdown check that runs but does not gate is decoration. This lives
    // here rather than in _checkGitHubIssues because that method exempts
    // agentSkills, and markdown gating must not be exempt.
    if (hasMarkdownWorkflow &&
        hasRulesetOrProtection &&
        !defaultBranchRequiredChecks.contains(markdownCheckContext)) {
      result.add('markdown.yml present but not a required check');
    }
    result.addAll(spotDriftIssues);
  }

  /// `examples.yml` is required only where markdown actually uses
  /// `package:snippets` fences, but applies to every repo kind that does.
  void _checkExamplesIssues(List<String> result) {
    if (hasExampleFences && !hasExamplesWorkflow) {
      result.add('Missing examples.yml');
    }
    if (!hasExamplesWorkflow) return;
    if (!hasCanonicalExamplesWorkflow) {
      result.add(
        'Non-canonical examples.yml '
        '(differs from canonical template or pinned SHA)',
      );
    }
    if (hasRulesetOrProtection &&
        !defaultBranchRequiredChecks.contains(examplesCheckContext)) {
      result.add('examples.yml present but not a required check');
    }
  }

  /// Whether this public repository runs its autosubmit workflow on
  /// `pull_request_target` without an active GitHub Actions event policy
  /// permitting it.
  bool get missingAutosubmitActionsPolicy =>
      !isPrivate &&
      autosubmitPullRequestTargetPath != null &&
      !hasAutosubmitActionsPolicy;

  void _checkGitHubIssues(List<String> result) {
    if (!autoMergeAllowed) {
      result.add('Auto-merge not enabled (allow_auto_merge = false)');
    }

    if ((hasAutosubmit || hasDependabot) && !hasAutosubmitLabel) {
      result.add('Missing "autosubmit" label on GitHub repository');
    }

    if (missingAutosubmitActionsPolicy) {
      result.add(
        'Missing GitHub Actions policy allowing pull_request_target for '
        '$autosubmitPullRequestTargetPath',
      );
    }

    if (kind == RepoKind.agentSkills) return;

    if (!hasRulesetOrProtection) {
      result.add('No branch protection or ruleset on $defaultBranch');
      return;
    }

    if (requiredChecks.isEmpty) {
      final msg = autoMergeAllowed
          ? 'CRITICAL: Auto-merge enabled with 0 required status checks '
                '(ungated merging!)'
          : 'Branch ruleset has 0 required status checks';
      result.add(msg);
      return;
    }

    final unclamped = requiredChecks.where((c) => c.length > 100).toList();
    if (unclamped.isNotEmpty) {
      result.add(
        'Branch ruleset has ${unclamped.length} required check(s) >100 chars '
        '(will fail to match truncated GHA check names)',
      );
    }

    if (hasCi && !_hasPrimaryCiCheck) {
      final expectedStr = expectedCiCheckPrefixes.isNotEmpty
          ? expectedCiCheckPrefixes.join('/')
          : 'analyze/test/build/validate';
      result.add(
        'Branch ruleset missing primary CI check '
        '(expected: $expectedStr)',
      );
    }
  }

  bool get _hasPrimaryCiCheck {
    if (expectedCiCheckPrefixes.isEmpty) return true;
    return requiredChecks.any(
      (req) => expectedCiCheckPrefixes.any(
        (prefix) => req == prefix || req.startsWith(prefix),
      ),
    );
  }

  bool get isAligned => issues.isEmpty;

  Map<String, dynamic> toJson() => {
    'name': name,
    'path': path,
    'kind': kind.name,
    'isArchived': isArchived,
    'isFork': isFork,
    'isPrivate': isPrivate,
    'defaultBranch': defaultBranch,
    'hasPubspec': hasPubspec,
    'sdkConstraint': sdkConstraint,
    'packageNames': packageNames,
    'hasPublishToNone': hasPublishToNone,
    'hasApiSummaryDevDep': hasApiSummaryDevDep,
    'hasApiTxt': hasApiTxt,
    'hasApiTest': hasApiTest,
    'hasAnalysisOptions': hasAnalysisOptions,
    'analysisInclude': analysisInclude,
    'strictCasts': strictCasts,
    'strictInference': strictInference,
    'strictRawTypes': strictRawTypes,
    'customLintsCount': customLints.length,
    'workflowFiles': workflowFiles,
    'hasCi': hasCi,
    'hasLowerBound': hasLowerBound,
    'hasCogComp': hasCogComp,
    'hasAutosubmit': hasAutosubmit,
    'hasDependabot': hasDependabot,
    'hasPublish': hasPublish,
    'hasPrettierRc': hasPrettierRc,
    'hasMarkdownWorkflow': hasMarkdownWorkflow,
    'hasPrettierIgnore': hasPrettierIgnore,
    'spotDriftIssues': spotDriftIssues,
    'hasExampleFences': hasExampleFences,
    'hasExamplesWorkflow': hasExamplesWorkflow,
    'hasCanonicalExamplesWorkflow': hasCanonicalExamplesWorkflow,
    'autoMergeAllowed': autoMergeAllowed,
    'hasAutosubmitActionsPolicy': hasAutosubmitActionsPolicy,
    'hasRulesetOrProtection': hasRulesetOrProtection,
    'requiredChecks': requiredChecks,
    'defaultBranchRulesetId': defaultBranchRulesetId,
    'defaultBranchRequiredChecks': defaultBranchRequiredChecks,
    'issues': issues,
    'isAligned': isAligned,
  };
}
