---
name: pr-create
description: Create a GitHub pull request for the current DropSweep branch from its commits, using the repository template and labels.
---

# Create a DropSweep pull request

Use `gh` for `timokoethe/DropSweep`, with `origin` as the Git remote and `main` as the base branch.

## Check the branch

- Confirm GitHub CLI authentication, a named branch other than `main`, and a clean working tree.
- Check for an existing open PR for the branch. If one exists, report its URL.
- Refresh `origin/main` and require at least one commit in `origin/main..HEAD`. If there are no commits, report the blocker before pushing or creating a PR.

## Prepare the title and labels

- Read the commit subjects and bodies in `origin/main..HEAD` and inspect the diff from the merge base to `HEAD`.
- For a single commit, strip the Conventional Commit prefix, including an optional scope and breaking-change marker, from the subject. Capitalize the first letter and preserve the remaining characters.
- For multiple commits, write a title that describes the combined change.
- Apply the existing label for the commit type. For mixed commit types, use the type that best matches the primary change in the diff.

  | Commit type | Label |
  | --- | --- |
  | `feat` | `enhancement` |
  | `fix` | `bug` |
  | `docs` | `documentation` |
  | `refactor` | `refactor` |
  | `chore` | `chore` |

- If the commit type is absent, missing from the table, or ambiguous, ask the user which existing label to use as the type label. Wait for their choice before pushing or creating the PR.
- Apply the `website` label only when all changed files are under `website/`. The release changelog in `.github/release.yml` excludes the entire PR when this label is present.

## Fill the PR template

Read `.github/PULL_REQUEST_TEMPLATE.md` and preserve its headings and checklist wording.

- Set `Area` from the changes. Use `App`, `Website`, or `App / Website` as applicable. For changes outside both areas, name the affected area.
- In **Summary**, replace the placeholder with the original commit body for a single-commit PR. If the body is empty, use the subject-derived title. For multiple commits, summarize the combined changes and their purpose using the commit messages and diff. Include the summary once.
- In **Testing**, record the checks actually performed or confirmed by the user. Include clear manual test steps when relevant. If none are known, state that testing is pending.
- Check only checklist items supported by the diff, completed work, or the user's confirmation. Remove the template's placeholder comments.

## Publish

Write the completed body to a temporary Markdown file outside the repository. Push the current branch to `origin` if needed, without creating commits or force-pushing. Create a regular PR using `gh pr create --repo timokoethe/DropSweep --base main --head <branch> --title <title> --body-file <file> --assignee @me` and add a `--label` flag for each applicable label.

Report the PR URL, title, assignee, and labels. Remove the temporary file.