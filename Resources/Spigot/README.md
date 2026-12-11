# 1MB BuildTools Shell Script

A little helper that I use on my macOS 26+ and Ubuntu 20+ systems to help me automatically run the steps to get buildtools, and build the desired Spigot jar.

## Deprecated

![Deprecated](https://img.shields.io/badge/status-deprecated-red)

> ⚠️ **Deprecated** – This script is no longer actively maintained.

We migrated our servers to [PaperMC](https://papermc.io). This helper remains available for occasional updates during the grace period before archival.

You're welcome to fork, modify, or use the script as-is, but future compatibility is not guaranteed.

## Usage

Run these commands from the directory containing [1MB-BuildTools.sh](./1MB-BuildTools.sh).

| Command | What it does |
| --- | --- |
| `bash 1MB-BuildTools.sh` | Builds the revision selected by Spigot's stable `latest` alias. |
| `bash 1MB-BuildTools.sh --rev 26.4` | Builds 26.4. If a newer revision is offered, press Enter or type `n` to keep 26.4. |
| `bash 1MB-BuildTools.sh --rev 26.4 --automatic` | Accepts a verified newer offer for 26.4 without prompting. |
| `bash 1MB-BuildTools.sh --versions` | Queries Spigot's metadata for the stable build and the newest numbered revision it can verify, then exits. |
| `bash 1MB-BuildTools.sh --reset` | Clears the local build workspace and cache, then exits. |
| `bash 1MB-BuildTools.sh --help` | Shows the wrapper's options. Short form `-h`. |

The stable alias and the newest published revision can differ. Adding `--automatic` to a default build still selects stable. A noninteractive build with an explicit revision keeps that revision unless you pass `--automatic`. If the version index is unavailable, the build can continue once it verifies the selected revision.

In a terminal, `--versions` highlights the stable version in white and the newest version in cyan. Set `NO_COLOR=1` for plain output. Redirected output is always plain text.

Version queries use Perl and either curl or wget. Builds also need Git and an installed JDK that matches the selected revision's Java range. Set `JAVA_HOME` to prefer a compatible JDK. The built `spigot-<version>.jar` goes next to the script.

If `server.properties` is present next to the script, the build checks its `server-port` (default `25565`) before compilation and again just before installing the JAR. The build stops if that TCP port is listening or the check fails. The script uses `ss` on Linux when available and `lsof` otherwise.

Run `--reset` by itself between builds. It removes the local `BuildTools/` directory, including its logs, plus `cachespigot.txt` and `cachespigot.txt.tmp`. It keeps installed Spigot JARs and their backups.

Thanks to everyone who used, starred, or contributed over time.

-- Floris
