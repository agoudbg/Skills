# Isolated verification harness and environment notes

## Script

`verify.sh` next to this file is the harness template for an npm + Prisma + Redis project. Adapt `SRC_DIR` (required), the environment block, and the smoke cases to the project.

```sh
SRC_DIR=/path/to/repo verify.sh sync install generate typecheck versions smoke cleanup
```

| Command | Effect |
|---|---|
| `sync` | rsync the repository into the isolated copy, excluding `node_modules`, `.git`, and `.env`; `--delete` removes stale files, so run `generate` again after every `sync` |
| `install` | `npm ci` inside the copy; proves the lockfile matches `package.json` |
| `generate` | Generation step, for example `npx prisma generate` |
| `typecheck` | `tsc --noEmit -p tsconfig.json` |
| `versions` | Print the installed versions of the key packages |
| `smoke` | Start a temporary Redis on a separate port, start the service with the `start` script from `package.json`, call the endpoints, stop the service by its listening port |
| `redis-up` / `redis-down` | Control the temporary Redis on its own |
| `cleanup` | Stop the temporary Redis and remove the logs |

Typical use: after every `package.json` change run `sync install generate typecheck smoke cleanup`. Skip `install` when only source files changed.

## Environment notes

- **npm cache blocked by the sandbox.** When `npm outdated` or `npm install` fails with `EPERM ... ~/.npm/_cacache`, point `npm_config_cache` at a temporary directory.
- **Side effects of redirecting `HOME`.** Prisma hardcodes its engine cache at `os.homedir()/.cache/prisma`, so running the Prisma CLI under the sandbox needs `HOME` in a temporary directory. git also finds `~/.gitconfig` through `HOME`, so commit with the real `HOME` or `commit.gpgsign` and the author identity are lost. Control npm's cache with `npm_config_cache` alone and add `HOME` only to the command that needs Prisma.
- **`export A=x B=$A`** expands `$A` to its old value on the same line. Put `HOME` and `npm_config_cache` on separate lines.
- **npm 11 and later skip dependency install scripts by default.** `@prisma/client` no longer generates the client in its postinstall; run `prisma generate` explicitly.
- **Stopping the service.** The pid recorded for a process started through `sh -c` can belong to a wrapper while the service is its child. Find the listener by port instead: `lsof -nP -tiTCP:$PORT -sTCP:LISTEN`. `lsof` exits with 1 when nothing matches, so add `|| true` in a script that uses `set -e` with `pipefail`.
- **Ports for temporary instances.** Never use the port of a service on the user's machine (for example a local Redis on 6379). Pick another port (for example 6399), run with `--save ""` and `--appendonly no`, and shut down with `shutdown nosave`.
- **Fetching official documentation.** `web_fetch` can time out or truncate long pages. Download with `curl` into a temporary directory and convert with `textutil -convert txt` before reading. For GitHub releases use `https://api.github.com/repos/<owner>/<repo>/releases/tags/<tag>`; tag names can carry a prefix such as `redis@6.0.0`.
- **Cleanup.** Stop temporary processes and remove the isolated copy and the cache directories at the end. Confirm the path lies inside the temporary directory before deleting.
