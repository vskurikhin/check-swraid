# check-swraid

`check_swraid_libsnmp.pl` is a Nagios plugin that monitors Linux software RAID via SNMP v2c.

- Keep the plugin executable and preserve its command-line options.
- Print one status line to stdout. Use Nagios exit codes 0 (OK), 1 (WARNING), 2 (CRITICAL), and 3 (UNKNOWN).
- Send debug output to stderr and redact the SNMP community string.
- Add regression tests in `t/check_swraid_libsnmp.t` and run `prove -r t` from the repository root.
- For integration tests, follow `README.md`. Set `SNMP_SWRAID_DIR` if the agent sources are outside `../snmp-swraid`.

## Implementation workflow

**Manager** → `developer` → `reviewer`

1. **Manager** defines the scope, technical approach, numbered acceptance criteria, and verification plan. Send the brief to `developer`. For planning-only requests, return the brief and stop.
2. **Developer** implements the brief, runs the relevant checks, and reports the changes, test results, and any gaps. Manager passes the same brief, current diff, and evidence to `reviewer`.
3. **Reviewer** independently checks the changes against each criterion without changing the implementation. End the review response with exactly one verdict on its own line.

### Review verdicts

- `OK` — All acceptance criteria are met, required checks are supported by evidence, and no blocking defects remain. Manager reports completion and any residual risks.
- `REWORK` — A criterion is unmet, required evidence is missing, or a blocking defect remains. Identify each blocker, cite the affected criterion or code location, and describe how to verify the fix.

On `REWORK`, Manager resolves any ambiguity and returns the findings to `developer`. The developer addresses each item and reruns the affected checks. Manager sends the updated diff and evidence to `reviewer` for another review. Repeat until the reviewer returns `OK` for the latest changes. If progress is blocked, Manager reports the blocker and keeps the task open.

Workflow statuses are independent of Nagios exit codes.

## Task files and reports

Use repository-relative paths. Manager writes each assignment before handing it off. Each role writes its own report.

| Role | Assignment | Report |
| --- | --- | --- |
| Manager | `.ai/manager/task-<NUMBER>.md` | `.ai/manager/report-<NUMBER>.md` |
| Developer | `.ai/developer/task-<NUMBER>.md` | `.ai/developer/report-<NUMBER>.md` |
| Reviewer | `.ai/reviewer/task-<NUMBER>.md` | `.ai/reviewer/report-<NUMBER>.md` |

- Use one four-digit number throughout the workflow, starting at `0001`. Reuse the assigned number. For a new unnumbered task, Manager chooses the next number after the highest existing task or report across all three directories. Never overwrite an unrelated task.
- Read existing assignments by exact path. The local `.ai` directories are ignored by Git. Pass the paths explicitly at each handoff and keep them out of commits.
- Each assignment states the task ID, title, matching ADR ID, goal, role-specific work, constraints, numbered acceptance criteria, and required evidence. Preserve the same criteria across roles.
- On rework, update the same files. Keep prior findings and their resolution in the report body. Refresh the date and status for the latest attempt.

### Report template

Write Markdown directly, without the surrounding code fence. Replace `<NUMBER>` in both IDs with the same four digits, `<title>` with the task title, and `<DATE>` with the report date in `YYYY-MM-DD` format. Replace `[OK|REWORK]` with exactly one value, `OK` or `REWORK`.

```markdown
- **TASK**: task-<NUMBER> — <title>
- **DECISION**: ADR-<NUMBER>
- **DATE**: <DATE>
- **STATUS**: [OK|REWORK]

# Checking Preconditions

State what was verified, what evidence was available, and what was missing.

# General

Summarize the request, work completed, decisions, and remaining blockers.

# Change area

List the files or components changed or inspected and the affected behavior.

# Acceptance criteria

For each numbered criterion, give the result and supporting evidence. Identify
checks that were not run and explain any required follow-up.
```

A developer's `OK` means ready for review. A reviewer's `OK` approves the reviewed revision. Manager may report `OK` for implementation only after that approval. For planning alone, Manager assesses the brief and records that implementation was outside scope. Use `REWORK` for incomplete work, blockers, or missing required evidence.
