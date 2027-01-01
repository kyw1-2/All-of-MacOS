# 9.18 · Codex works with another account

## What a press does

1. Waits while a chat of Codex has a turn under way, or a `codex` command runs outside its app.
2. Asks the account's own command whether it is still signed in. Codex isn't closed for one that is out.
3. Asks Codex's app to quit (never ends it), and waits until none of its commands runs.
4. Exchanges the two sign-in files under Codex's own locks, and opens the app again.

## Why the files change places

- Codex renews a sign-in and the one before stops working. With two copies, the one that renews first ends the other. So each lies in one place: `~/.codex/auth.json`, or the folder of its account in AOM's support folder (mode 600 in a folder of mode 700).
- A home for each account (`CODEX_HOME`), as Orca has it, splits the list of chats, and Codex's app doesn't take one.
- What is read of a file is whose it is: the user, the workspace and the address. Nothing of it is logged, shown or sent.
- `exchange.json` names the two accounts while it goes on. After a crash the next start finishes or undoes it by looking at whose sign-in lies where (`CodexExchange.recover`).

## When AOM leaves it alone

A key in place of a ChatGPT sign-in, a sign-in in the keychain, a link or a second name for the file, and `other_sessions` in it: OpenAI is building its own switch for two accounts, and then it is Codex's to change.

Nothing changes by itself, least of all at a limit: OpenAI's terms don't allow getting around one. OpenAI also limits how many paid accounts one device can use.

## Sources

- openai/codex `codex-rs/login/src/auth/storage.rs`, `storage_commit.rs`, `saved_sessions.rs` (locks, the whole-file write, two sessions), `app-server/README.md` "Saved accounts"
- stablyai/orca `src/main/codex-accounts` (a home for each account), Lampese/codex-switcher (saves the newest renewal back first). No code was taken.
- Apple, Human Interface Guidelines: Menus (a check mark for what is in effect, a verb for what a press does), Alerts (none for a common act that can be undone)
- OpenAI Help Center, "Understanding card and device limits in ChatGPT"
