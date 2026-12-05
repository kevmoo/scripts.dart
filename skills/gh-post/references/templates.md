# GitHub Post Templates & Field Mappings (`/gh-post`)

Reference templates, title examples, and GitHub YAML Issue Form mappings for
[`skills/gh-post/SKILL.md`](../SKILL.md).

## Title Pattern Examples (High-Signal vs. Slop)

| Post Type   | Format Pattern                      | High-Signal Example                                               | Slop Example to Avoid                            |
| :---------- | :---------------------------------- | :---------------------------------------------------------------- | :----------------------------------------------- |
| **Bug**     | `[subsystem] Failure on condition`  | `[analyzer] Crash with NullPointer when config.json is empty`     | `Bug in analyzer` or `[CRITICAL] System failure` |
| **Bug**     | `subsystem: Failure on condition`   | `cli: Flag --output fails when target directory is missing`       | `CLI tool is broken`                             |
| **Feature** | `[subsystem] Imperative capability` | `[auth] Support PKCE flow in OAuth2 authentication client`        | `Feature request: make authentication better`    |
| **Feature** | `request: Imperative capability`    | `request: avoid cascading releases when constraints allow update` | `Feature idea for melos`                         |
| **PR**      | `type(scope): imperative summary`   | `feat(orient): add remote repo support and bot filter`            | `Updates and fixes`                              |

## 1. Bug Report Template (`draft_github_<owner>_<repo>_issue.md`)

Always place `# <Proposed Title>` on Line 1 of the draft artifact (stripped via
`tail -n +3` when passing `--body-file -` to `gh issue create`), and open Line 1
of the body directly with the exact problem statement (unlabelled BLUF; no
`### Summary` or historical preamble). Disclose AI assistance in one closing
line; never label verbatim tool output as AI-assisted:

````markdown
# [subsystem] Imperative or descriptive defect title

1-sentence statement of the exact broken behavior and trigger condition (never open with historical backstory).

- **Root cause**: [`<file>#L<start>-L<end>`](https://github.com/<owner>/<repo>/blob/<commit>/<file>#L<start>-L<end>) <concise factual explanation>.
- **Impact**: <1-sentence user or build impact>.

### Proposed Fix

- <Concrete, completable change 1>
- <Concrete, completable change 2>

<details>
<summary><b>Detailed reproduction & compiler/CLI output</b></summary>

1. Execute `tool_name --flag value` on `<commit_hash>`:

```text
<literal error output, exception message, or raw stack trace>
```

</details>

_Root cause and proposed fix drafted with AI assistance._
````

### 1B. Performance / Multi-Cause Bug Report Template (Tight Summary + `<details>`)

Use this structure when filing multi-cause performance, bundle-size, or
deep-investigation issues (scoped to a single owning team/subsystem) so
maintainers can triage the top-level human gist in `< 15` seconds while
encapsulating raw traces and reproducibility tables inside `<details>`:

```markdown
# [subsystem] Imperative performance or multi-cause defect title

1-sentence summary of the defect, measured overhead, and trigger condition on `<route_or_command>` (`@ <commit>`):

1. **<Root Cause 1> (`<metric>`)**: [`<file>#L<start>-L<end>`](https://github.com/<owner>/<repo>/blob/<commit>/<file>#L<start>-L<end>) <1-sentence explanation>.
2. **<Root Cause 2> (`<metric>`)**: [`<file>#L<start>-L<end>`](https://github.com/<owner>/<repo>/blob/<commit>/<file>#L<start>-L<end>) <1-sentence explanation>.

Addressing these reduces:
- **<Metric 1>**: **from `<pre>` to `<post>` (`<N>x` smaller/faster)**
- **<Metric 2>**: **from `<pre>` to `<post>` (`<N>x` smaller/faster)**

<details>
<summary><b>Detailed Breakdown, Repro Steps & Measurements</b></summary>

### Steps to Reproduce

1. <Step 1>
2. <Step 2>

### Pre-Change vs. Post-Change Measurements

| Metric | Pre-Change (`<commit>`) | Post-Change | Delta (%) | Speedup / Reduction |
| :--- | :--- | :--- | :--- | :--- |
| **<Metric>** | `<pre>` | `<post>` | `<pct>%` | **`<N>x`** |

</details>

_Root-cause analysis drafted with AI assistance._
```

## 2. Feature Proposal Template (`draft_github_<owner>_<repo>_issue.md`)

```markdown
# request: imperative capability summary

1-sentence statement of the capability gap or problem to solve (no historical preamble).

### Proposed Solution

- Concrete description of the proposed interface, behavior, or flag
- Key edge case or compatibility handling

### Acceptance Criteria

- [ ] Criterion 1
- [ ] Criterion 2
```

## 3. Pull Request Artifact Preview & Body Template (`draft_github_<owner>_<repo>_pr.md`)

Follow the Five Principles (`workflow-outbound-five-principles`) and Explicit 3D
Paranoia Header (`workflow-3d-paranoia-tiers`) rules in
[../SKILL.md](../SKILL.md#step-3-draft-into-an-artifact-first), and strip lines
1–4 (`tail -n +5`) when passing `--body-file -` to `gh pr create`:

```markdown
# feat(scope): imperative summary

🛡️ Paranoia Tier: Ring <0..4B> (<Label>) · Confidence: <High|Low> · Door: <🚪 One-Way | 🔄 Two-Way>

<1–3 sentences or short bullets stating the intent/why and any non-obvious design callouts, breaking changes, or intentional workarounds. Omit prose if the title + `Fixes #<issue_number>` already says it all.>

Fixes #<issue_number>
```

### Conditional Benchmark `<details>` Example (`FU3`)

Include a `<details>` block on a PR **only** when reporting empirical
`Before vs. After` benchmark measurements (never to repeat diffs or file lists):

```markdown
<details>
<summary><b>Benchmark measurements (AI-assisted)</b></summary>

| Metric           | Pre-Change | Post-Change | Delta (%) | Speedup |
| :--------------- | :--------- | :---------- | :-------- | :------ |
| Cold scan (`ms`) | `420 ms`   | `95 ms`     | `-77.4%`  | `4.42x` |

</details>
```

## Mapping Standard Sections to GitHub YAML Issue Forms

When a repository uses GitHub Issue Forms (`.github/ISSUE_TEMPLATE/*.yml`), the
issue body is rendered as sequential H3 markdown sections matching each form
element's `label:` attribute. Map conceptual anti-slop sections to the form's
specific fields:

| Conceptual Section     | Common YAML Field IDs               | Rendered Form Heading                                   |
| :--------------------- | :---------------------------------- | :------------------------------------------------------ |
| **Trigger Command**    | `command`, `repro_command`          | `### Command`                                           |
| **Context & Problem**  | `description`, `context`, `problem` | `### Description` or `### Context`                      |
| **Reasoning / Impact** | `reasoning`, `motivation`           | `### Reasoning`                                         |
| **Proposed Solution**  | `solution`, `proposal`, `idea`      | `### Proposed Solution`                                 |
| **Additional Context** | `additional_context`, `comments`    | `### Additional Context` (put Acceptance Criteria here) |

## 4. Submission CLI & Manual Web Form Templates (`Step 5`)

When submitting an approved draft artifact via `gh`, strip the artifact preview
header lines and pass `--body-file -` (never inline `--body "line 1\nline 2"`):

```bash
# For Issues (strip Line 1 '# <Proposed Title>' + Line 2 blank line):
tail -n +3 <draft_artifact_path> | gh issue create -R owner/repo \
  --title "[subsystem] Imperative Title" --body-file -

# For Pull Requests (strip '# <Proposed Title>' + '🛡️ Paranoia Tier:' header):
tail -n +5 <draft_artifact_path> | gh pr create \
  --title "feat(scope): imperative summary" --body-file -
```

For **Manual Web Form Mode** (when the user requests a pre-filled browser link
to paste manually), emit a URL artifact targeting:
`https://github.com/<owner>/<repo>/issues/new?title=<url_encoded_title>`
