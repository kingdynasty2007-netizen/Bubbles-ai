# AGENTS.md: rules for every AI editor working on this repo

## Project
Flutter Android app (package `pocketstrike`, Android application ID `com.pocketstrike.pocketstrike`), forked and renamed "Bubbles-ai". It is an AI assistant with a ReAct agent loop that is being extended to control the phone (open apps, contacts, clipboard, Accessibility-based screen control). Dart sources are in lib/, native Kotlin is in android/app/src/main/kotlin/com/pocketstrike/pocketstrike/MainActivity.kt.

Method channels: "com.pocketstrike.app/gallery" (existing, do not modify) and "com.pocketstrike.app/system" (phone control).

## Hard rules
1. Work only on the branch named in the task. Never commit to or merge into main. Merge into feat/native-bridge only when the user says so.
2. Change only the files the task names. If another file must change, stop and ask first.
3. No refactors, renames, reformatting, or "cleanup" outside the task.
4. Do not rename the app or change the package name or application ID.
5. Do not add dependencies or packages unless the task says so.
6. Never return fabricated data. A tool that cannot get real information must return an honest "unavailable" message.
7. Never add QUERY_ALL_PACKAGES. Request each Android permission at runtime only when a feature first needs it.
8. Never log or print API keys, contact names or numbers, or message contents.
9. Do not hide failures: no continue-on-error, no deleting tests, no lowering lint levels to pass CI.

## Speed rules (the agent must be fast)
- Prefer deterministic code and deep links over asking the model.
- Cache expensive lookups (for example the installed-app list).
- Do not add fixed sleeps. Wait for real signals.
- Keep text sent to the model short.

## Checks before reporting done
Run `flutter analyze` and `flutter test`. CI (.github/workflows/android-apk.yml) runs build-apk and checks jobs on pushes to feat/* branches. Report the CI result. If something fails, quote the first real error verbatim with about 30 lines of log. Do not report success unless you saw it pass.

## Commits and reports
Short imperative commit messages. Final report must list: files changed, full diff, analyze result, test result, CI run link and result, commit hash.

## Stop-and-ask
If a problem is outside the task scope, or the task seems to require an architectural decision, stop and report instead of proceeding.
END