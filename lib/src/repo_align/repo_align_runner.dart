import 'dart:convert';
import 'dart:io';

import 'package:collection/collection.dart';
import 'package:io/ansi.dart';
import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

import '../shared/spot_sync.dart';
import 'actions_policies.dart';
import 'canonical_templates.dart';
import 'models.dart';
import 'repo_align_scanner.dart';

class RepoAlignRunner {
  final RepoAlignScanner scanner;

  new({RepoAlignScanner? scanner}) : scanner = scanner ?? RepoAlignScanner();

  Future<void> runCheck({
    String? targetRepo,
    String? targetDir,
    bool jsonOutput = false,
  }) async {
    final report = await scanner.scanPortfolioAsync(
      targetRepo: targetRepo,
      targetDir: targetDir,
    );
    final results = report.repos;

    if (jsonOutput) {
      final jsonStr = const JsonEncoder.withIndent('  ')
          .convert(results.map((r) => r.toJson()).toList());
      print(jsonStr);
      return;
    }

    print('');
    print(
      styleBold.wrap('📊 ${scanner.owner} Repositories Alignment Audit Report'),
    );
    print(
      'Scanned ${results.length} repositories under '
      '${targetDir ?? scanner.baseDirPath}\n',
    );

    final activeResults = results
        .where((r) => r.kind != RepoKind.legacyOrIgnored && !r.isArchived)
        .toList();
    final legacyResults = results
        .where((r) => r.kind == RepoKind.legacyOrIgnored || r.isArchived)
        .toList();

    _printSummaryTable(activeResults);
    _printIssues(activeResults);
    _printLegacySummary(legacyResults);
    _printUnclassifiedSummary(report.unclassifiedRepos);
  }

  void _printSummaryTable(List<RepoAlignmentStatus> activeResults) {
    print(
      '| Repository | Kind | Strict Mode | api.txt | Lower Bound | CogComp | '
      'Autosubmit | Dependabot | Auto-Merge | Status |',
    );
    print(
      '| :--- | :--- | :---: | :---: | :---: | :---: | :---: | :---: | :---: '
      '| :--- |',
    );

    for (final r in activeResults) {
      final strictIcon = _strictModeIcon(r);
      final apiIcon = _apiTxtIcon(r);
      final lbIcon = _lowerBoundIcon(r);
      final ccIcon = _complexityIcon(r);
      final asIcon = _autosubmitIcon(r);
      final dbIcon = r.hasDependabot ? '✅' : '❌';
      final amIcon = r.autoMergeAllowed ? '✅' : '❌';
      final status = r.isAligned
          ? '🟢 Aligned'
          : '🔴 ${r.issues.length} Drift(s)';

      final line =
          '| **`${r.name}`** | ${r.kind.name} | $strictIcon | $apiIcon | '
          '$lbIcon | $ccIcon | $asIcon | $dbIcon | $amIcon | $status |';
      print(line);
    }
    print('');
  }

  String _strictModeIcon(RepoAlignmentStatus r) {
    if (r.hasFullStrictMode) return '✅';
    if (r.strictCasts || r.strictInference || r.strictRawTypes) return '⚠️';
    return '❌';
  }

  String _apiTxtIcon(RepoAlignmentStatus r) {
    if (!r.requiresApiSummary) return '-';
    if (r.hasApiTxt && r.hasApiTest && r.hasApiSummaryDevDep) return '✅';
    if (r.hasApiTxt || r.hasApiTest || r.hasApiSummaryDevDep) return '⚠️';
    return '❌';
  }

  String _lowerBoundIcon(RepoAlignmentStatus r) {
    if (r.hasLowerBound) return '✅';
    if (r.requiresLowerBound) return '❌';
    return '-';
  }

  String _complexityIcon(RepoAlignmentStatus r) {
    if (r.hasCogComp) return '✅';
    if (r.requiresStandardCiWorkflows) return '❌';
    return '-';
  }

  String _autosubmitIcon(RepoAlignmentStatus r) {
    if (!r.hasAutosubmit) return '❌';
    if (!r.hasAutosubmitLabel || r.missingAutosubmitActionsPolicy) return '⚠️';
    return '✅';
  }

  void _printIssues(List<RepoAlignmentStatus> activeResults) {
    final drifted = activeResults.where((r) => !r.isAligned).toList();
    if (drifted.isEmpty) {
      print(
        green.wrap(
          '🎉 All active repositories are fully aligned with '
          'canonical standards!',
        ),
      );
      return;
    }

    print(
      styleBold.wrap(
        '⚠️ Identified Gaps & Alignment Issues (${drifted.length} repos):',
      ),
    );
    for (final r in drifted) {
      print('\n${cyan.wrap('📦 ${r.name}')} (${r.kind.name}):');
      for (final issue in r.issues) {
        print('  - 🔴 $issue');
      }
    }
  }

  void _printLegacySummary(List<RepoAlignmentStatus> legacyResults) {
    if (legacyResults.isEmpty) return;
    final names = legacyResults.map((r) => r.name).join(', ');
    final count = legacyResults.length;
    final msg = '📦 Legacy / Ignored Repositories ($count): $names';
    print('\n${styleDim.wrap(msg)}\n');
  }

  void _printUnclassifiedSummary(List<String> unclassifiedRepos) {
    if (unclassifiedRepos.isEmpty) return;
    final names = unclassifiedRepos.join(', ');
    final count = unclassifiedRepos.length;
    final msg =
        '❓ Unclassified Repositories ($count — add to active or ignore in '
        '~/.config/kscripts/repos.yaml): $names';
    print('\n${yellow.wrap(msg)}\n');
  }

  void runFix({
    String? targetRepo,
    String? targetDir,
    bool fixLints = false,
    bool fixCi = false,
    bool fixGitHub = false,
    bool fixApiSummary = false,
    bool fixSpot = false,
    bool dryRun = false,
  }) {
    final domains = _resolveFixDomains(
      fixLints: fixLints,
      fixApiSummary: fixApiSummary,
      fixCi: fixCi,
      fixSpot: fixSpot,
      fixGitHub: fixGitHub,
    );
    final results = scanner.scanAll(
      targetRepo: targetRepo,
      targetDir: targetDir,
    );
    final targets = results
        .where((r) => r.kind != RepoKind.legacyOrIgnored && !r.isArchived)
        .toList();

    print(
      styleBold.wrap(
        '🛠️ Running Alignment Remediation (${dryRun ? 'DRY-RUN' : 'LIVE'}):',
      ),
    );

    final needsLocalDir = domains.any((d) => d != 'github');
    for (final r in targets) {
      print('\nProcessing ${cyan.wrap(r.name)} (${r.kind.name})...');
      _fixRepoDomains(r, domains, needsLocalDir: needsLocalDir, dryRun: dryRun);
    }

    print('\n${green.wrap('✅ Remediation pass completed.')}\n');
  }

  void _fixRepoDomains(
    RepoAlignmentStatus r,
    Set<String> domains, {
    required bool needsLocalDir,
    required bool dryRun,
  }) {
    if (domains.contains('github')) _fixGitHubSettings(r, dryRun: dryRun);
    if (!needsLocalDir) return;
    if (!Directory(r.path).existsSync()) {
      print(
        '  ⚠️ Skipping local file fixes for ${r.name}: '
        'not cloned at ${r.path}',
      );
      return;
    }
    if (domains.contains('lints')) _fixAnalysisOptions(r, dryRun: dryRun);
    if (domains.contains('api_summary')) _fixApiSummary(r, dryRun: dryRun);
    if (domains.contains('ci')) _fixCiWorkflows(r, dryRun: dryRun);
    if (domains.contains('spot')) _fixSpotBlocks(r, dryRun: dryRun);
  }

  static Set<String> _resolveFixDomains({
    required bool fixLints,
    required bool fixApiSummary,
    required bool fixCi,
    required bool fixSpot,
    required bool fixGitHub,
  }) {
    final requested = {
      if (fixLints) 'lints',
      if (fixApiSummary) 'api_summary',
      if (fixCi) 'ci',
      if (fixSpot) 'spot',
      if (fixGitHub) 'github',
    };
    return requested.isEmpty
        ? const {'lints', 'api_summary', 'ci', 'spot', 'github'}
        : requested;
  }

  void _fixSpotBlocks(RepoAlignmentStatus r, {required bool dryRun}) {
    final updated = applyRepoSpotStamping(Directory(r.path), dryRun: dryRun);
    for (final relPath in updated) {
      final verb = dryRun ? 'Would stamp' : 'Stamped';
      print('  📌 $verb SPOT blocks in $relPath');
    }
  }

  void _fixApiSummary(RepoAlignmentStatus r, {required bool dryRun}) {
    if (!r.requiresApiSummary) return;

    for (final pub in _discoverPackagePubspecs(r.path)) {
      _fixSinglePackageApiSummary(pub, r.path, dryRun: dryRun);
    }
  }

  List<File> _discoverPackagePubspecs(String repoPath) {
    final rootPub = File(p.join(repoPath, 'pubspec.yaml'));
    final pubFiles = <File>[];
    try {
      final doc = loadYaml(rootPub.readAsStringSync());
      if (doc is! YamlMap) return pubFiles;
      final workspace = doc['workspace'];
      if (workspace is YamlList) {
        for (final member in workspace) {
          pubFiles.add(
            File(p.join(repoPath, member.toString(), 'pubspec.yaml')),
          );
        }
        return pubFiles;
      }
      pubFiles.add(rootPub);
      final pkgsDir = Directory(p.join(repoPath, 'packages'));
      if (pkgsDir.existsSync()) {
        for (final sub in pkgsDir.listSync().whereType<Directory>()) {
          pubFiles.add(File(p.join(sub.path, 'pubspec.yaml')));
        }
      }
    } catch (_) {}
    return pubFiles;
  }

  void _fixSinglePackageApiSummary(
    File pub,
    String repoPath, {
    required bool dryRun,
  }) {
    if (!pub.existsSync()) return;
    try {
      final doc = loadYaml(pub.readAsStringSync());
      if (doc is! YamlMap ||
          doc['publish_to']?.toString() == 'none' ||
          doc['version'] == null) {
        return;
      }

      final pkgDir = pub.parent;
      final deps = doc['dependencies'];
      final devDeps = doc['dev_dependencies'];
      final hasDep = devDeps is YamlMap && devDeps.containsKey('api_summary');
      final hasTest =
          (deps is YamlMap && deps.containsKey('test')) ||
          (devDeps is YamlMap && devDeps.containsKey('test'));

      _ensureApiSummaryDevDep(
        pub,
        pkgDir,
        repoPath,
        hasDep,
        hasTest: hasTest,
        dryRun: dryRun,
      );
      _ensureApiTestFile(pkgDir, repoPath, dryRun: dryRun);
      _ensureApiTxtFile(pkgDir, repoPath, hasDep, dryRun: dryRun);
    } catch (e) {
      print('  ⚠️ Error processing ${pub.path}: $e');
    }
  }

  void _ensureApiSummaryDevDep(
    File pub,
    Directory pkgDir,
    String repoPath,
    bool hasDep, {
    required bool hasTest,
    required bool dryRun,
  }) {
    if (hasDep && hasTest) return;
    final action = dryRun ? 'Would add' : 'Adding';
    final relPub = p.relative(pub.path, from: repoPath);
    print('  📝 $action api_summary dev_dependency in $relPub');
    if (dryRun) return;
    Process.runSync('dart', [
      'pub',
      'add',
      if (!hasDep) 'dev:api_summary',
      if (!hasTest) 'dev:test',
    ], workingDirectory: pkgDir.path);
  }

  void _ensureApiTestFile(
    Directory pkgDir,
    String repoPath, {
    required bool dryRun,
  }) {
    final testFile = File(p.join(pkgDir.path, 'test', 'api_test.dart'));
    if (testFile.existsSync()) return;
    final action = dryRun ? 'Would create' : 'Creating';
    final relDir = p.relative(pkgDir.path, from: repoPath);
    print('  📝 $action test/api_test.dart in $relDir');
    if (dryRun) return;
    final testDir = Directory(p.join(pkgDir.path, 'test'));
    if (!testDir.existsSync()) testDir.createSync();
    testFile.writeAsStringSync(canonicalApiTest);
  }

  void _ensureApiTxtFile(
    Directory pkgDir,
    String repoPath,
    bool hasDep, {
    required bool dryRun,
  }) {
    final apiTxt = File(p.join(pkgDir.path, 'api.txt'));
    if (apiTxt.existsSync() && hasDep) return;
    final action = dryRun ? 'Would generate' : 'Generating';
    final relDir = p.relative(pkgDir.path, from: repoPath);
    print('  📝 $action api.txt in $relDir');
    if (dryRun) return;
    if (!hasDep) {
      Process.runSync('dart', ['pub', 'get'], workingDirectory: pkgDir.path);
    }
    final res = Process.runSync('dart', [
      'run',
      'api_summary',
      '--write',
    ], workingDirectory: pkgDir.path);
    if (res.exitCode != 0) {
      print(
        '  ⚠️ Failed to generate api.txt for ${pkgDir.path}: ${res.stderr}',
      );
    }
  }

  void _fixAnalysisOptions(RepoAlignmentStatus r, {required bool dryRun}) {
    if (!r.hasPubspec) return;

    final analysisFile = File(p.join(r.path, 'analysis_options.yaml'));
    if (r.hasAnalysisOptions &&
        r.hasFullStrictMode &&
        r.analysisInclude ==
            'package:dart_flutter_team_lints/analysis_options.yaml') {
      return;
    }

    final existingExcludes = _readExistingAnalyzerExcludes(analysisFile);
    final action = dryRun ? 'Would update' : 'Updating';
    print('  📝 $action analysis_options.yaml to canonical standard');
    if (!dryRun) {
      analysisFile.writeAsStringSync(
        renderCanonicalAnalysisOptions(excludes: existingExcludes),
      );
    }
  }

  List<String> _readExistingAnalyzerExcludes(File analysisFile) {
    if (!analysisFile.existsSync()) return const [];
    try {
      final doc = loadYaml(analysisFile.readAsStringSync());
      final analyzer = doc is YamlMap ? doc['analyzer'] : null;
      final exclude = analyzer is YamlMap ? analyzer['exclude'] : null;
      if (exclude is YamlList) {
        return exclude.map((e) => e.toString()).toList();
      }
    } catch (_) {}
    return const [];
  }

  void _fixCiWorkflows(RepoAlignmentStatus r, {required bool dryRun}) {
    final workflowsDir = Directory(p.join(r.path, '.github', 'workflows'));
    if (!workflowsDir.existsSync() && !dryRun) {
      workflowsDir.createSync(recursive: true);
    }

    _fixLowerBound(r, workflowsDir, dryRun: dryRun);
    _fixComplexity(r, workflowsDir, dryRun: dryRun);
    _fixAutosubmit(r, workflowsDir, dryRun: dryRun);
    _fixDependabot(r, dryRun: dryRun);
    _fixMarkdown(r, workflowsDir, dryRun: dryRun);
    _fixExamples(r, workflowsDir, dryRun: dryRun);
  }

  /// Creates `examples.yml` where markdown uses `package:snippets` fences, and
  /// rewrites an existing one that drifted from the canonical template.
  void _fixExamples(
    RepoAlignmentStatus r,
    Directory workflowsDir, {
    required bool dryRun,
  }) {
    final String verb;
    if (!r.hasExamplesWorkflow) {
      if (!r.hasExampleFences) return;
      verb = dryRun ? 'Would create' : 'Creating';
    } else if (!r.hasCanonicalExamplesWorkflow) {
      verb = dryRun ? 'Would update' : 'Updating';
    } else {
      return;
    }
    print('  🚀 $verb .github/workflows/examples.yml');
    if (dryRun) return;
    // An existing `examples.yaml` is rewritten in place rather than duplicated.
    final yaml = File(p.join(workflowsDir.path, 'examples.yaml'));
    (yaml.existsSync() ? yaml : File(p.join(workflowsDir.path, 'examples.yml')))
        .writeAsStringSync(canonicalExamplesWorkflow);
  }

  /// Markdown standardization applies to every repo kind -- there is no
  /// eligibility gate here, unlike the Dart-specific workflows.
  void _fixMarkdown(
    RepoAlignmentStatus r,
    Directory workflowsDir, {
    required bool dryRun,
  }) {
    if (!r.hasPrettierRc) {
      print('  📝 ${dryRun ? 'Would create' : 'Creating'} .prettierrc.json');
      if (!dryRun) {
        File(p.join(r.path, '.prettierrc.json'))
            .writeAsStringSync(canonicalPrettierRc);
      }
    }

    if (!r.hasMarkdownWorkflow) {
      print(
        '  🚀 ${dryRun ? 'Would create' : 'Creating'} .github/workflows/markdown.yml',
      );
      if (!dryRun) {
        File(p.join(workflowsDir.path, 'markdown.yml'))
            .writeAsStringSync(canonicalMarkdownWorkflow);
      }
    }

    if (r.hasPrettierIgnore) {
      print('  🧹 ${dryRun ? 'Would delete' : 'Deleting'} .prettierignore');
      if (!dryRun) File(p.join(r.path, '.prettierignore')).deleteSync();
    }
  }

  void _fixLowerBound(
    RepoAlignmentStatus r,
    Directory workflowsDir, {
    required bool dryRun,
  }) {
    if (!r.requiresLowerBound || r.hasLowerBound) return;
    final lbFile = File(p.join(workflowsDir.path, 'lower_bound.yml'));
    print(
      '  🚀 ${dryRun ? 'Would create' : 'Creating'} .github/workflows/lower_bound.yml',
    );
    if (!dryRun) lbFile.writeAsStringSync(canonicalLowerBoundWorkflow);
  }

  void _fixComplexity(
    RepoAlignmentStatus r,
    Directory workflowsDir, {
    required bool dryRun,
  }) {
    if (!r.requiresStandardCiWorkflows || r.hasCogComp) return;
    final ccFile = File(p.join(workflowsDir.path, 'complexity.yml'));
    print(
      '  🚀 ${dryRun ? 'Would create' : 'Creating'} .github/workflows/complexity.yml',
    );
    if (!dryRun) ccFile.writeAsStringSync(canonicalComplexityWorkflow);
  }

  void _fixAutosubmit(
    RepoAlignmentStatus r,
    Directory workflowsDir, {
    required bool dryRun,
  }) {
    if (r.hasAutosubmit || r.kind == RepoKind.agentSkills) return;
    final asFile = File(p.join(workflowsDir.path, 'autosubmit.yml'));
    print(
      '  🚀 ${dryRun ? 'Would create' : 'Creating'} .github/workflows/autosubmit.yml',
    );
    if (!dryRun) asFile.writeAsStringSync(canonicalAutosubmitWorkflow);
  }

  void _fixDependabot(RepoAlignmentStatus r, {required bool dryRun}) {
    if (!r.requiresDependabot) return;
    if (r.hasDependabot && r.hasCanonicalDependabot) return;
    final dbFile = File(p.join(r.path, '.github', 'dependabot.yml'));
    final verb = r.hasDependabot
        ? (dryRun ? 'Would update' : 'Updating')
        : (dryRun ? 'Would create' : 'Creating');
    print('  🤖 $verb .github/dependabot.yml');
    if (!dryRun) {
      dbFile.parent.createSync(recursive: true);
      dbFile.writeAsStringSync(canonicalDependabotConfig);
    }
  }

  void _fixGitHubSettings(RepoAlignmentStatus r, {required bool dryRun}) {
    // Markdown/examples gating, auto-merge, the autosubmit label, and the
    // pull_request_target Actions policy run for every active repo kind
    // (including agentSkills).
    _fixRequiredChecks(r, dryRun: dryRun);
    _fixAutoMerge(r, dryRun: dryRun);
    _fixAutosubmitLabel(r, dryRun: dryRun);
    _fixAutosubmitPolicy(r, dryRun: dryRun);
  }

  void _fixAutoMerge(RepoAlignmentStatus r, {required bool dryRun}) {
    if (r.autoMergeAllowed) return;
    print(
      '  🌐 ${dryRun ? 'Would enable' : 'Enabling'} auto-merge on '
      'GitHub (${scanner.owner}/${r.name})',
    );
    if (!dryRun) {
      Process.runSync('gh', [
        'repo',
        'edit',
        '${scanner.owner}/${r.name}',
        '--enable-auto-merge',
      ]);
    }
  }

  void _fixAutosubmitLabel(RepoAlignmentStatus r, {required bool dryRun}) {
    if ((!r.hasAutosubmit && !r.hasDependabot) || r.hasAutosubmitLabel) return;
    print(
      '  🏷️  ${dryRun ? 'Would create' : 'Creating'} "autosubmit" label on '
      'GitHub (${scanner.owner}/${r.name})',
    );
    if (!dryRun) {
      Process.runSync('gh', [
        'label',
        'create',
        'autosubmit',
        '--repo',
        '${scanner.owner}/${r.name}',
        '--color',
        '0E8A16',
        '--description',
        'Automatically merge PR when CI passes',
        '--force',
      ]);
    }
  }

  void _fixAutosubmitPolicy(RepoAlignmentStatus r, {required bool dryRun}) {
    if (!r.missingAutosubmitActionsPolicy) return;
    final workflowPath = r.autosubmitPullRequestTargetPath!;
    print(
      '  🛡️  ${dryRun ? 'Would create' : 'Creating'} Actions event policy '
      'allowing pull_request_target for $workflowPath '
      '(${scanner.owner}/${r.name})',
    );
    if (dryRun) return;

    final payload = autosubmitActionsPolicyPayload(workflowPath);
    final tmpDir = Directory.systemTemp.createTempSync('repo_align_');
    try {
      final tmp = File(p.join(tmpDir.path, 'actions_policy.json'))
        ..writeAsStringSync(jsonEncode(payload));
      final create = scanner.processRunner('gh', [
        'api',
        '--method',
        'POST',
        'repos/${scanner.owner}/${r.name}/actions/policies',
        '--input',
        tmp.path,
      ]);
      if (create.exitCode != 0) {
        print(
          '  ${red.wrap('⚠️  Failed to create Actions policy: '
          '${create.stderr}')}',
        );
        return;
      }
      print('  ✓ Created Actions event policy for $workflowPath');
    } finally {
      tmpDir.deleteSync(recursive: true);
    }
  }

  /// Appends [markdownCheckContext] and [examplesCheckContext] (for each
  /// workflow present on the default branch) to the default-branch ruleset's
  /// required status checks. A check that runs but does not gate is
  /// decoration.
  ///
  /// The rulesets API cannot PATCH-merge `required_status_checks`, so the whole
  /// `rules` array has to be read, amended, and PUT back -- once, so that two
  /// missing contexts never produce two rulesets or two racing writes.
  void _fixRequiredChecks(RepoAlignmentStatus r, {required bool dryRun}) {
    final missing = missingGatingContexts(r);
    if (missing.isEmpty) return;

    for (final context in missing) {
      print(
        '  🔒 ${dryRun ? 'Would require' : 'Requiring'} '
        '"$context" check on ${r.defaultBranch}',
      );
    }
    if (dryRun) return;

    final rulesetId = r.defaultBranchRulesetId;
    if (rulesetId == null) {
      _createBranchRuleset(r, dryRun: dryRun);
      return;
    }

    final read = Process.runSync('gh', [
      'api',
      'repos/${scanner.owner}/${r.name}/rulesets/$rulesetId',
    ]);
    if (read.exitCode != 0) {
      print('  ${red.wrap('⚠️  Failed to read ruleset $rulesetId')}');
      return;
    }

    final ruleset = jsonDecode(read.stdout as String) as Map<String, dynamic>;

    Map<String, dynamic>? payload;
    for (final context in missing) {
      if (rulesetRequiresContext(ruleset, context)) {
        print('  ✓ "$context" already required (added since scan)');
        continue;
      }
      payload = appendRequiredCheck(ruleset, context);
      if (payload == null) {
        print(
          '  ${red.wrap('⚠️  Ruleset has no required_status_checks rule')}',
        );
        return;
      }
    }
    if (payload == null) return;

    final tmpDir = Directory.systemTemp.createTempSync('repo_align_');
    try {
      final tmp = File(p.join(tmpDir.path, 'ruleset.json'))
        ..writeAsStringSync(jsonEncode(payload));
      final write = Process.runSync('gh', [
        'api',
        '--method',
        'PUT',
        'repos/${scanner.owner}/${r.name}/rulesets/$rulesetId',
        '--input',
        tmp.path,
      ]);
      if (write.exitCode != 0) {
        print('  ${red.wrap('⚠️  Failed to update ruleset: ${write.stderr}')}');
      }
    } finally {
      tmpDir.deleteSync(recursive: true);
    }
  }

  void _createBranchRuleset(RepoAlignmentStatus r, {required bool dryRun}) {
    print(
      '  🚀 ${dryRun ? 'Would create' : 'Creating'} '
      'ruleset for ${r.defaultBranch}',
    );
    if (dryRun) return;

    final checks = <Map<String, dynamic>>[
      for (final context in missingGatingContexts(r))
        {'context': context, 'integration_id': githubActionsAppId},
    ];
    for (final check in r.expectedCiCheckPrefixes) {
      checks.add({'context': check, 'integration_id': githubActionsAppId});
    }

    final payload = {
      'name': 'default',
      'target': 'branch',
      'enforcement': 'active',
      'conditions': {
        'ref_name': {
          'include': const <String>['~DEFAULT_BRANCH'],
          'exclude': const <String>[],
        },
      },
      'rules': [
        {'type': 'deletion'},
        {'type': 'non_fast_forward'},
        if (checks.isNotEmpty)
          {
            'type': 'required_status_checks',
            'parameters': {
              'required_status_checks': checks,
              'strict_required_status_checks_policy': false,
            },
          },
      ],
    };

    final tmpDir = Directory.systemTemp.createTempSync('repo_align_');
    try {
      final tmp = File(p.join(tmpDir.path, 'ruleset.json'))
        ..writeAsStringSync(jsonEncode(payload));
      final create = Process.runSync('gh', [
        'api',
        '--method',
        'POST',
        'repos/${scanner.owner}/${r.name}/rulesets',
        '--input',
        tmp.path,
      ]);
      if (create.exitCode != 0) {
        final err = create.stderr;
        print('  ${red.wrap('⚠️  Failed to create ruleset: $err')}');
        return;
      }
      print('  ✓ Created new branch ruleset');
    } finally {
      tmpDir.deleteSync(recursive: true);
    }
  }
}

/// Renders [canonicalAnalysisOptions], preserving any existing
/// `analyzer: exclude:` entries from [excludes].
String renderCanonicalAnalysisOptions({List<String> excludes = const []}) {
  if (excludes.isEmpty) return canonicalAnalysisOptions;
  final block = [
    'analyzer:',
    '  exclude:',
    for (final item in excludes) '    - ${_formatYamlScalar(item)}',
  ].join('\n');
  return canonicalAnalysisOptions.replaceFirst('analyzer:', block);
}

String _formatYamlScalar(String value) {
  if (RegExp(r'[*:#{}\[\]&!|>%@`\s]').hasMatch(value)) {
    return "'${value.replaceAll("'", "''")}'";
  }
  return value;
}

/// The gating contexts whose workflow exists in [r] but which the
/// default-branch ruleset does not yet require.
List<String> missingGatingContexts(RepoAlignmentStatus r) => [
  if (r.hasMarkdownWorkflow &&
      !r.defaultBranchRequiredChecks.contains(markdownCheckContext))
    markdownCheckContext,
  if (r.hasExamplesWorkflow &&
      !r.defaultBranchRequiredChecks.contains(examplesCheckContext))
    examplesCheckContext,
];

/// Whether [ruleset] already requires [context].
bool rulesetRequiresContext(Map<String, dynamic> ruleset, String context) {
  final rules = ruleset['rules'] as List<dynamic>? ?? const [];
  for (final rule in rules) {
    if (rule is! Map || rule['type'] != 'required_status_checks') continue;
    final params = rule['parameters'] as Map<String, dynamic>?;
    final checks =
        params?['required_status_checks'] as List<dynamic>? ?? const [];
    if (checks.any((c) => c is Map && c['context'] == context)) return true;
  }
  return false;
}

/// Builds the ruleset PUT payload with [context] appended, or `null` if the
/// ruleset has no `required_status_checks` rule to append to.
///
/// Only the writable subset of the ruleset is forwarded; `id`, `source`,
/// `created_at`, `_links` and friends are server-owned. The rule parameters are
/// mutated in place so sibling rules and untouched parameters ride along
/// unchanged.
Map<String, dynamic>? appendRequiredCheck(
  Map<String, dynamic> ruleset,
  String context,
) {
  final rules = (ruleset['rules'] as List).cast<Map<String, dynamic>>();
  final target = rules.firstWhereOrNull(
    (Map<String, dynamic> rule) => rule['type'] == 'required_status_checks',
  );
  if (target == null) return null;

  final params = target['parameters'] as Map<String, dynamic>;
  final checks = (params['required_status_checks'] as List).toList()
    ..add({'context': context, 'integration_id': githubActionsAppId});
  params['required_status_checks'] = checks;

  return {
    'name': ruleset['name'],
    'target': ruleset['target'],
    'enforcement': ruleset['enforcement'],
    'bypass_actors': ruleset['bypass_actors'] ?? <dynamic>[],
    'conditions': ruleset['conditions'],
    'rules': rules,
  };
}

/// The GitHub App id for GitHub Actions. Pinning `integration_id` stops a
/// third-party app from satisfying a required check.
const int githubActionsAppId = 15368;
