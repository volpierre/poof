# Security

Please report problems privately: on the repository page, open **Security → Report a vulnerability**.

What Poof is designed to withstand:

- An app that lies about its name or identifier to get another app's data, or macOS's own, moved to the Trash.
- Links that lead out of the folders Poof looks in.
- File names made to look like commands. Poof runs macOS tools directly, never through a shell, and passes paths as
  arguments.
- Other programs trying to inject code into Poof (it uses Apple's hardened runtime).

Poof runs as you, without administrator rights, and only moves files to the Trash. Releases are not notarized by Apple.
