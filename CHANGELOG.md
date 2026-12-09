# Changelog

All notable changes to this project will be documented in this file.

## [1.2.4] - 2026-12-09

### Added
- Pause/resume automatic syncs with a next-run countdown in the menu bar.
- Auto-suggest ignoring `node_modules`, `.venv`, `.git` and other heavy folders when adding a folder.
- Bulk-delete guard that pauses before more than 100 remote deletions and requires explicit approval.
- Optional pause on battery and bandwidth limit, both off by default.

## [1.2.1] - 2026-12-09

### Added
- **Sync History**: every run, every transferred/deleted file, and the exact rclone error per failed file, with All/Failed/Changes filters, Retry, Copy Error, and Open Log.
- **Faster syncs**: 10 parallel file transfers, 16 parallel checks, and a 32 MB Drive chunk size.
- **Automatic retries**: 3 retries after a failure (10 s, 30 s, 60 s), except for expired Google credentials.
- **Fast intervals**: every 30 seconds, every minute, and every 5 minutes.
- **Change check**: a dry-run preview of pending uploads/deletes with Apply Now.
- **Red menu bar icon** when a sync is failing or an account needs reconnecting.
- **Signed, notarized releases** with automatic version bumps on `main`, and Sparkle self-updates.
- **Large-folder guard**: folders with 10,000+ files (or that take too long to count) pause before syncing and require explicit approval; adding `node_modules`/`.venv` exclusions resolves the block.

### Changed
- Replaced the GitHub release check with Sparkle automatic updates.

## [1.2.0] - 2026-11-13

### Added
- **Reconnect expired Google accounts**: when Google revokes a token, the menu bar shows "Google sign-in expired" with a Reconnect button. The new token is written onto the existing remote, so folders stay attached. The Accounts tab also offers Reconnect for any account, which is how an existing shared-client account moves to a personal OAuth client.
- **Bring-your-own Google OAuth client**: Client ID and Client Secret fields in the Connect Account sheet, with a step-by-step Google Cloud Console guide, since rclone's shared client is being retired during 2026. The shared client remains available behind a toggle with a warning. Adding a second account reuses the first account's client.
- **Real error messages** during sign-in, with hints for `invalid_client`, `invalid_grant` (consent screen still in "Testing" expires tokens after 7 days), `access_denied`, Drive API not enabled, and the sign-in port being in use.
- **Two-way sync**: folders can be configured to synchronize changes in both directions.
- Waiting state with a "browser didn't open?" link, cancel, and a 3-minute timeout.
- `docs/GoogleDriveOnboarding.md` with the root-cause analysis and further onboarding ideas.

### Fixed
- **Google Drive onboarding**: The Connect Account flow never actually ran the Google sign-in. It issued a single `rclone config create ... --non-interactive`, which on current rclone prints its next question (the shared client ID retirement warning) and exits 0; the app treated that as success and showed an account with no token. The flow now runs `rclone authorize drive` for the browser sign-in, writes the remote with the token and every state-machine answer supplied, and verifies the account with `rclone about` before showing it as connected. Any failure after the remote is created removes it again. Fixes #11.
- **Renaming an account** copied only the token, dropping `client_id`/`client_secret`. It now copies every stored key.
- Syncs now skip files that cannot be deleted and retry transient failures instead of aborting the whole folder.

### Changed
- The support section now says "Donate" with a heart instead of "Buy me a coffee", and the "Danger Zone" reset section was removed.
- Buttons show a pointing hand cursor on hover, and the Donate row is clickable across its full width.
- The Sync settings tab icon uses the same monochrome style as the other tabs.

## [1.1.3] - 2026-03-10

### Added
- **In-App OAuth Flow**: Integrated a browser-based Google Drive authentication flow directly within the app, removing the need for terminal-based rclone setup.
- **Redesigned Add Account Sheet**: A new UI that guides the user through account naming and authentication.
- **Improved Build/Install Logic**: Automated application installation to `/Applications` and launch during deployment.

## [1.1.1] - 2026-03-09

### Added
- **Filtering Support**: Added the ability to exclude specific files and directories from syncing (e.g., `node_modules`, `.git`, `*.tmp`). Includes a new TextEditor UI in the Add/Edit Folder sheets to input ignore patterns.
- **Native Architectures**: Updated the build script (`deploy.sh`) to build separate Apple Silicon (`arm64`) and Intel (`x86_64`) apps instead of a Universal binary, reducing app size and ensuring native performance.
- Added `CHANGELOG.md` to track project updates.

### Fixed
- Fixed an edge case where tracking suffixed volumes (like `/Volumes/media` -> `/Volumes/media-1`) would fail if resolving the original baseline path back from the suffixed path.
