# Contributing

Thank you for taking the time to contribute! ❤️

These guidelines help streamline the contribution process for everyone involved. By following them, you'll make it easier for maintainers to review your work and collaborate with you effectively.

You can contribute in many ways: writing code, improving documentation, reporting bugs, requesting features, or creating tutorials and blog posts. Every contribution, large or small, helps make Boring Notch better.

## Table of Contents

- [Localizations](#localizations)
- [Contributing Code](#contributing-code)
  - [Before You Start](#before-you-start)
  - [Setting Up Your Environment](#setting-up-your-environment)
  - [Making Changes](#making-changes)
  - [Smart Suppress for Another Agent App](#smart-suppress-for-another-agent-app)
  - [Pull Requests](#pull-requests)
<!-- - [Code Style Guidelines](#code-style-guidelines) -->
- [Reporting Bugs](#reporting-bugs)
- [Feature Requests](#feature-requests)
- [Getting Help](#getting-help)

## Localizations

Please submit all translations to [Crowdin](https://crowdin.com/project/boring-notch). New strings added to the `dev` branch from code changes will sync automatically to Crowdin, and Crowdin will automatically open a new PR with translations to allow us to integrate them.

## Contributing Code

### Before You Start

- **Check existing issues**: Before creating a new issue or starting work, search existing issues to avoid duplicates.
- **Discuss major changes**: For significant features or major changes, please open an issue first to discuss your approach with maintainers and the community.
<!-- - **Review the code style**: Familiarize yourself with our code style guidelines below to ensure consistency. -->

> [!IMPORTANT]
> All code contributions must be based on the `dev` branch, not `main`. Documentation changes should be based on `main` instead.

### Setting Up Your Environment

1. **Fork the repository**: Click the "Fork" button at the top of the repository page to create your own copy.

2. **Clone your fork**:
   ```bash
   git clone https://github.com/{your-username}/boring.notch.git
   cd boring.notch
   ```
   Replace `{your-username}` with your GitHub username.

3. **Switch to the `dev` branch**:
   ```bash
   git checkout dev
   ```
   All code contributions must be based on the `dev` branch, not `main`. Documentation changes should be based on `main` instead.

5. **Create a new feature branch**:
   ```bash
   git checkout -b feature/{your-feature-name}
   ```
   Replace `{your-feature-name}` with a descriptive name. Use lowercase letters, numbers, and hyphens only (e.g., `feature/add-dark-mode` or `fix/notification-crash`).

### Making Changes

1. **Make your changes**: Implement your feature or bug fix. Write clean, well-documented code <!-- following the project's style guidelines. -->

2. **Test your changes**: Ensure your changes work as expected and don't break existing functionality.

3. **Commit your changes**:
   ```bash
   git add .
   git commit -m "Add descriptive commit message"
   ```
   Write clear, concise commit messages that explain what your changes do and why.

4. **Keep your branch up to date**:
   Regularly sync your branch with the latest changes from the `dev` branch to avoid conflicts.

5. **Push to your fork**:
   ```bash
   git push origin feature/{your-feature-name}
   ```

### Smart Suppress for Another Agent App

Smart Suppress keeps a card from popping up over the session you are already looking at. How well it can do that depends on the app the agent runs in:

| Level | Hosts | What Cove knows |
|---|---|---|
| Precise | A terminal tab (iTerm2, Ghostty, tmux...), a Code session of any Claude Desktop on the Mac (its focus stamp), a Codex desktop thread (its window title) | Which session is on screen |
| Coarse | An IDE's terminal, a native agent app (Cursor, Antigravity...), a terminal Cove cannot inspect | Only that the app is in front |
| Unknown | A process with no app above it (a detached server) | Nothing: the card shows |

A coarse host treats "the app is in front" as "the session is in view" (Settings → Agents lets you turn that off), which is wrong when the app shows several sessions. Making a host precise takes one small adapter, and not every app can have one. Check first whether it can:

1. **Does the window title change with the session?** Read it with Accessibility (`AXUIElementCopyAttributeValue(..., kAXTitleAttribute)`) while you switch sessions. (Claude Desktop's never does; the Codex desktop app's does, and that is all its adapter needs.)
2. **Does the app write a "last focused" or "last viewed" marker somewhere?** Watch its data folder while you switch sessions in it. A script like this prints every file whose content changes:

   ```python
   import hashlib, os, sys, time
   root = os.path.expanduser(sys.argv[1])          # e.g. ~/Library/Application Support/<App>
   def snap():
       out = {}
       for d, _, files in os.walk(root):
           for f in files:
               p = os.path.join(d, f)
               try: out[p] = os.stat(p).st_mtime_ns
               except OSError: pass
       return out
   prev, t0 = snap(), time.time()
   while time.time() - t0 < 60:
       time.sleep(0.4); cur = snap()
       for p, m in cur.items():
           if prev.get(p) != m: print(f"{time.time()-t0:5.1f}s {p}")
       prev = cur
   ```

   Switch session A → B, wait, B → A, wait, then another app and back. A marker that moves to the session you switched to, and to the one showing when you come back, is what Claude Desktop's `lastFocusedAt` does.
3. **Can the app be asked?** AppleScript, a CLI, or a local server it exposes.

If none of the three works, the host stays coarse. If one does, write the adapter:

- **The contract** is yes, no or can't tell. "Can't tell" falls back to the coarse answer; an adapter never guesses.
- **The model** is `Packages/AgentHub/Sources/AgentHub/ClaudeDesktopFocus.swift` (about 100 lines, reads only the files that changed) and its tests in `Packages/AgentHub/Tests/AgentHubTests/HostVisibilityTests.swift`. Hook it into `TerminalVisibilityDetector.liveIsTerminalFrontmost` and `liveIsSessionTabVisible`, and take the host out of `isCoarseHost`.
- **Cheap and safe**: the app-level check runs on the main thread, so it must not block (no subprocess, no AppleScript). Anything slower belongs to the tab-level check, which runs on a background thread.

You do not have to write Swift to help. Opening an issue with what steps 1 to 3 found for an app is enough for us to write the adapter.

### Pull Requests

1. **Create a pull request**: Go to the original repository and click "New Pull Request." Select your feature branch and set the base branch to `dev`.

2. **Write a detailed description**: Your PR should include:
   - A clear title summarizing the changes
   - A detailed description of what was changed and why
   - Reference to any related issues (e.g., "Fixes #123" or "Relates to #456")
   - Screenshots or screen recordings for UI changes

3. **Respond to feedback**: Maintainers may request changes.

4. **Be patient**: Reviews take time. Maintainers will get to your PR as soon as they can.

<!-- ## Code Style Guidelines

- Follow the existing code style and conventions used in the project
- Write clear, self-documenting code with meaningful variable and function names
- Add comments for complex logic or non-obvious implementations
- Ensure your code is properly formatted before committing
- Remove any debugging code, console logs, or commented-out code before submitting -->

## Reporting Bugs

When reporting bugs, please include:

- A clear, descriptive title
- Steps to reproduce the issue
- Expected behavior vs. actual behavior
- Screenshots or error messages if applicable
- Your environment details (OS version, app version, etc.)

## Feature Requests

Feature requests are welcome! Please:

- Check if the feature has already been requested
- Clearly describe the feature and its use case
- Explain why this feature would be valuable to users
- Be open to discussion and alternative approaches

## Getting Help

If you need help or have questions:

- Check the project documentation
- Search existing issues for similar questions
- Open a new issue with the "question" label
- Join our [community Discord server](https://discord.com/servers/boring-notch-1269588937320566815)

---

Thank you for contributing to Boring Notch! Your efforts help make this project better for everyone. 🎉
