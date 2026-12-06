---
status: implemented
area: downloads
platforms:
  - macos
---

# Downloads Scanning

## Purpose

Identify the items currently stored in the user's Downloads folder.

## User Story

As a user, I want DropSweep to scan my Downloads folder so that I can see what can be cleaned up.

## Acceptance Criteria

- The Downloads folder is scanned whenever the menu opens, including the first opening after launch. Initializing the app does not start a scan.
- During cleanup, opening the menu or requesting a manual refresh does not start a competing scan. Cleanup refreshes the results when it finishes.
- Regular files and folders directly inside Downloads are included unless excluded by the rules below.
- Hidden items and symbolic links at the Downloads root are skipped. Folder sizes include nested regular files, including hidden ones, and exclude symbolic links and their targets.
- Files and folders directly inside Downloads with `.crdownload`, `.download`, `.part`, `.partial`, `.opdownload`, or `.filepart` extensions are skipped, case-insensitively. These entries do not contribute to counts, sizes, categories, or the cleanup list, regardless of whether a download is still active.
- Once an otherwise eligible entry is renamed to a visible filename without an excluded extension, it is included on the next scan.
- A scan failure is shown in the menu.
- If a file or subfolder disappears during a scan, it is skipped. A folder directly inside Downloads is also skipped if it is replaced while its size is being calculated. The scan still counts the remaining items and contents.
- If Downloads itself disappears or is replaced during the scan, or an item cannot be read for another reason, the scan fails and cleanup stays disabled until a successful scan.

## Manual Verification

- Launch DropSweep, open its menu, and verify the Downloads summary appears. Add an item while the menu is closed and verify reopening updates the summary.
- Reopen the menu during cleanup and verify the cleanup progress remains visible until the final refresh completes.

- With empty Downloads, verify that no items or categories appear.
- Add a PDF, an image, a ZIP archive, and a normal visible folder. Verify their counts and sizes are included.
- Add files ending in each excluded extension, including an uppercase `.CRDOWNLOAD`, and a visible folder ending in `.download` with contents. Verify none contribute to the summary or categories.
- Rename a temporary download to its completed filename, reopen the menu, and verify it now appears in its normal category.
- Move the listed test items to the Trash and verify entries with the excluded extensions directly inside Downloads remain untouched. Verify hidden root items also remain untouched and hidden contents inside a normal listed folder move with that folder.
- Add a `.crdownload` test file inside a normal visible folder. Verify its size contributes to the folder size and that it moves with the folder when cleanup is confirmed.
- Where practical, make a listed test item inaccessible before confirming cleanup and verify the existing partial-failure alert still appears.
- In a disposable test folder inside Downloads, remove read access to a visible subfolder (also test one nested inside another visible folder). Refresh and verify a scan error appears and cleanup is disabled. Restore access, refresh, and verify normal counts, sizes, and cleanup are available again.
- While scanning a large disposable test folder in Downloads, move a test file out of it in Finder. Verify the scan completes and cleanup remains available for the remaining items.

## Limitations

- The filter uses only the six listed filename extensions, not browser process state. Active downloads with other extensions or written directly to a final filename are not excluded. Abandoned temporary downloads with a listed extension remain excluded.
- The filter applies only to entries directly inside Downloads. A normal visible folder is treated as one cleanup item: incomplete downloads inside it still contribute to its size and move to the Trash with the folder. This feature does not guarantee protection of every active download.
