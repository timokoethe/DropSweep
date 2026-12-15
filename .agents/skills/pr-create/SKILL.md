---
name: pr-create
description: Create a GitHub pull request for the current BorrowBack branch from its single commit, using the repository template and labels.
---

# Create a BorrowBack pull request

Use `gh` for `timokoethe/BorrowBack`, with `origin` as the Git remote and `main` as the base branch.

## Check the branch

- Confirm GitHub CLI authentication, a named branch other than `main`, and a clean working tree.
- Check for an existing open PR for the branch. If one exists, report its URL.
- Refresh `origin/main` and require exactly one commit in `origin/main..HEAD`. Require `HEAD` to have exactly one parent commit (check with `git show -s --format=%P HEAD`). If a check fails, report the blocker before pushing or creating a PR.

## Prepare the title and labels

- Read the subject and body of `HEAD`. Strip the Conventional Commit prefix, including an optional scope and breaking-change marker, from the subject. Capitalize the first letter and preserve the remaining characters.
- Apply the existing label for the original commit type.

  | Commit type | Label |
  | --- | --- |
  | `feat` | `enhancement` |
  | `fix` | `bug` |
  | `docs` | `documentation` |
  | `refactor` | `refactor` |
  | `chore` | `chore` |

- If the commit type is absent or missing from the table, ask the user which existing label to use as the type label. Wait for their choice before pushing or creating the PR.
- Inspect the PR diff against `origin/main` using the merge base. Add `website` for changes under `website/`. For mixed App and Website changes, apply `website` only if explicitly requested because `.github/release.yml` excludes PRs with this label from the release changelog.

## Fill the PR template

Read `.github/pull_request_template.md` and preserve its headings and checklist wording.

- Set `Area` from the changes. Use `App`, `Website`, or `App / Website` as applicable. For changes outside both areas, name the affected area.
- In **Summary**, replace the placeholder with the original commit body and include it once. If the commit body is empty, use the subject-derived title as the summary.
- In **Verification**, record the checks actually performed or confirmed by the user. If none are known, state that verification is pending.
- Check only checklist items supported by the diff, completed work, or the user's confirmation. Remove the template's placeholder comments.

## Publish

Write the completed body to a temporary Markdown file outside the repository. Push the current branch to `origin` if needed, without creating commits or force-pushing. Create a regular PR using `gh pr create --repo timokoethe/BorrowBack --base main --head <branch> --title <title> --body-file <file> --assignee @me` and add a `--label` flag for each applicable label.

Report the PR URL, title, assignee, and labels. Remove the temporary file.