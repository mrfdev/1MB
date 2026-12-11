#!/usr/bin/env bash

# @Filename: 1MB-BuildTools.sh
# @Version: 2.18.3, build 112
# @Release: December 11th, 2026
# @Description: Builds the latest stable Spigot server or a selected revision.
# @Contact: I am @floris on Twitter, and mrfloris in MineCraft.
# @Discord: @mrfloris on https://discord.gg/floris
# @Install: chmod +x 1MB-BuildTools.sh
# @Syntax: ./1MB-BuildTools.sh [--rev REVISION] [--automatic]
# @URL: Latest source, wiki, & support: https://scripts.1moreblock.com/

# @News: > ⚠️ **Deprecated** – This script is no longer actively maintained as I've fully switched to PaperMC for which I also have an Update script.

### CONFIGURATION
#
# Declarations here you can customize to your preferred setup.
# Generally only if you actually have to. Check Wiki for details.
#
###

_jarBuildtools="BuildTools.jar"
# https://github.com/SpigotMC/BuildTools/releases

_javaMemory=""
# "" = uses the default
# "-Xmx2G" = maximum memory allocation pool of memory for JVM.
# "-Xms1G" = initial memory allocation pool of memory for JVM.
# For Spigot / Paper servers we recommend -Xms10G -Xmx10G for 16GB systems.
# More details here: https://stackoverflow.com/questions/14763079/

### FUNCTIONS AND CODE
#
# ! WE ARE DONE, STOP EDITING BEYOND THIS POINT !
#
###

# What to call the cache-file (default: cache.txt)
_cacheFile="cachespigot.txt"

_javaBin=""
# Leave empty for auto-discovery of java path, and 
# if this fails, you could hard code the path, as exampled below:
# _javaBin="/Library/Java/JavaVirtualMachines/jdk-24.0.2.jdk/Contents/Home/bin/java"

_dirScript="" #leave empty for auto discovery
# example: _dirScript="/Users/floris/MinecraftServer/_development"

_verboseOutput=false
# true: The output of the JVE will be visible, else it will try to be hidden

# jvm startup parameters
_javaParams="-Dfile.encoding=UTF-8 -Dapple.awt.UIElement=true"
# -Dfile.encoding=UTF-8 (UTF-8 characters will be saved properly in the log files, and should correctly display in the console.)
# -Dapple.awt.UIElement=true (Helps on macOS to not show icon in cmd-tab)
# -Dhttps.protocols=TLSv1 (Temporary fix for older discordsrv, you can ignore this one probably)
# --compile craftbukkit (In case you have a reason to build craftbukkit)

_spigotVersionsUrl="https://hub.spigotmc.org/versions"
_jsonBtUrl="https://api.github.com/repos/SpigotMC/BuildTools/releases/latest"
_buildToolsReleases="https://github.com/SpigotMC/BuildTools/releases"

_debug=true
# Debug mode off or on? Default: true (means it spits out progress)

### FUNCTIONS AND CODE
#
# ! WE ARE DONE, STOP EDITING BEYOND THIS POINT !
#
###

# some code to help us

function usage {
    cat <<'EOF'
Usage: ./1MB-BuildTools.sh [--rev REVISION] [--automatic]
       ./1MB-BuildTools.sh --versions
       ./1MB-BuildTools.sh --reset
  --rev REVISION   Build a published Minecraft revision, such as 26.4.
                   The default is latest, Spigot's stable alias.
  --automatic      Accept a verified newer offer for an explicit revision.
  --versions       Report the stable and newest published revisions, then exit.
  --reset          Remove BuildTools/ and the cache files. Keep installed JARs and backups.
  -h, --help       Show this help.
EOF
}

_revision=latest
_automatic=false
_versionsOnly=false
_reset=false
_optionCount=$#
_revisionPattern='^[0-9]+([.][0-9]+)+(-[a-zA-Z0-9]+([.-][a-zA-Z0-9]+)*)?$'
while [ "$#" -gt 0 ]; do
    case "$1" in
    --rev)
        if [ "$#" -lt 2 ]; then
            printf '%s\n' '--rev requires a revision.' >&2
            exit 2
        fi
        _revision="$2"
        shift
        ;;
    --rev=*)
        _revision="${1#--rev=}"
        ;;
    --automatic)
        _automatic=true
        ;;
    --versions)
        _versionsOnly=true
        ;;
    --reset)
        if [ "$_optionCount" -ne 1 ]; then
            printf '%s\n' 'Run --reset by itself.' >&2
            exit 2
        fi
        _reset=true
        ;;
    -h|--help)
        usage
        exit 0
        ;;
    *)
        printf 'Unknown option %s\n' "$1" >&2
        usage >&2
        exit 2
        ;;
    esac
    shift
done
if [[ $_revision != latest && ! $_revision =~ $_revisionPattern ]]; then
    printf 'Invalid revision %s. Use latest or a version such as 26.4.\n' "$_revision" >&2
    exit 2
fi

function script_directory {
    local source="${BASH_SOURCE[0]}" target
    if [ -n "$_dirScript" ]; then
        (cd -P -- "$_dirScript" && pwd -P)
        return
    fi
    while [ -h "$source" ]; do
        target=$(readlink "$source") || return 1
        if [[ $target == /* ]]; then
            source="$target"
        else
            source="$(dirname "$source")/$target"
        fi
    done
    (cd -P -- "$(dirname "$source")" && pwd -P)
}

if [ "$_reset" = true ]; then
    if ! _dirBase=$(script_directory) || [ -z "$_dirBase" ] || [ "$_dirBase" = / ]; then
        printf '%s\n' 'Could not resolve a build directory for --reset.' >&2
        exit 1
    fi
    if ! rm -rf -- "$_dirBase/BuildTools" ||
        ! rm -f -- "$_dirBase/$_cacheFile" "$_dirBase/$_cacheFile.tmp"; then
        exit 1
    fi
    printf 'Reset BuildTools and the cache in %s.\n' "$_dirBase"
    exit 0
fi

if ! command -v perl >/dev/null; then
    printf '%s\n' 'Perl is required to read Spigot metadata.' >&2
    exit 1
fi

if command -v curl >/dev/null; then
    _jsonGet="curl -f -L -sS"
    _jarDownload="curl -f -L -sS -o"
    if [ "$_verboseOutput" = true ]; then
        _jsonGet="curl -f -L"
        _jarDownload="curl -f -L -o"
    fi
elif command -v wget >/dev/null; then
    _jsonGet="wget -q -O -"
    _jarDownload="wget -q -O"
    if [ "$_verboseOutput" = true ]; then
        _jsonGet="wget -O -"
        _jarDownload="wget -O"
    fi
else
    printf '%s\n' 'Install curl or wget to read Spigot metadata.' >&2
    exit 1
fi

function spigot_revision_info {
    local manifest
    manifest=$($_jsonGet "$_spigotVersionsUrl/$1.json") || return 1
    printf '%s' "$manifest" | perl -MJSON::PP -0777 -e '
        my $data = <STDIN> // "";
        my $info = eval { decode_json($data) };
        exit 1 unless ref($info) eq "HASH" && ($info->{name} // "") =~ /\A[0-9]+(?:\.[0-9]+)*[a-z]*\z/;
        # BuildTools defaults legacy manifests to Java 7 through 8.
        my $range = $info->{javaVersions} // [51, 52];
        exit 1 unless ref($range) eq "ARRAY" && @$range == 2 &&
            $range->[0] =~ /\A[0-9]+\z/ && $range->[1] =~ /\A[0-9]+\z/ &&
            $range->[0] >= 51 && $range->[0] <= $range->[1];
        printf "%s %d %d\n", $info->{name}, $range->[0] - 44, $range->[1] - 44;
    '
}

function published_revisions {
    local versionIndex
    versionIndex=$($_jsonGet "$_spigotVersionsUrl/") || return 1
    printf '%s\n' "$versionIndex" |
        perl -nE 'say $1 while m{href="([0-9]+(?:\.[0-9]+)+)\.json"}g' |
        LC_ALL=C sort -Vru
}

function report_versions {
    local stableInfo stableBuild stableRevision revisions revision info build newestRevision newestBuild
    local stableColor="" newestColor="" resetColor=""
    if [ -t 1 ] && [ "${TERM:-dumb}" != dumb ] && [ -z "${NO_COLOR:-}" ]; then
        stableColor=$'\033[1;97m'
        newestColor=$'\033[1;96m'
        resetColor=$'\033[0m'
    fi

    stableInfo=$(spigot_revision_info latest) || stableInfo=""
    stableBuild="${stableInfo%% *}"

    if revisions=$(published_revisions); then
        while IFS= read -r revision; do
            [ -n "$revision" ] || continue
            info=$(spigot_revision_info "$revision") || continue
            build="${info%% *}"
            if [ -z "$newestRevision" ]; then
                newestRevision="$revision"
                newestBuild="$build"
            fi
            if [ "$build" = "$stableBuild" ]; then
                stableRevision="$revision"
                break
            fi
            [ -n "$stableBuild" ] || break
        done <<< "$revisions"
    fi

    if [ -n "$stableBuild" ]; then
        printf 'Latest stable (--rev latest): %sbuild %s\n' "${stableRevision:+$stableColor$stableRevision$resetColor, }" "$stableBuild"
    else
        printf 'Could not verify --rev latest at %s/latest.json.\n' "$_spigotVersionsUrl" >&2
    fi
    if [ -n "$newestRevision" ]; then
        printf 'Newest published (--rev %s%s%s): build %s\n' "$newestColor" "$newestRevision" "$resetColor" "$newestBuild"
    else
        printf 'Could not verify the newest published revision at %s/.\n' "$_spigotVersionsUrl" >&2
    fi
    [ -n "$stableBuild" ] && [ -n "$newestRevision" ]
}

if [ "$_versionsOnly" = true ]; then
    report_versions
    exit $?
fi

# theme
B="\\033[1m"; Y="\\033[33m"; C="\\033[36m"; X="\\033[91m"; R="\\033[0m"

if ! _dirBase=$(script_directory) || [ -z "$_dirBase" ]; then
    printf '%s\n' 'Could not resolve the build directory.' >&2
    exit 1
fi

_cacheFile="$_dirBase/$_cacheFile"
_dirBuildtools="$_dirBase/BuildTools/"
_jarBuildtoolsPath="${_dirBuildtools}$_jarBuildtools"

### FUNCTIONS

# oops = spit out failure and exit script
#   $1 <- the msg
# okay = spit out success and exit script
#   $1 <- the msg
# debug = echo out debug information or a command
#   1=cmd <- $2, $3 else: the msg
# cache = updates cache last-run state and msg
#   $1 <- true|false, $2 <- msg

function _output {
    case "$1" in
    oops)
        _args="${*:2}"; _prefix="(Script Halted!)";
        echo -e "\\n$B$Y$_prefix$X $_args $R" >&2
        cache false "$_prefix $_args" # Updating _cacheFile
        rm -f "$_cacheFile.tmp" # Clean up; removing temp _cacheFile.
        exit 1
    ;;
    okay)
        _args="${*:2}"; _prefix="(Info)";
        echo -e "\\n$B$Y$_prefix$C $_args $R" >&2
        cache true "$_prefix $_args"
        rm -f "$_cacheFile.tmp" # Clean up; removing temp _cacheFile.
        exit 0
    ;;
    debug)
        _args="${*:2}"; _prefix="(Debug)";
        if [ "$_debug" == true ]; then
            if [ "$2" != 1 ]; then
                echo -e "$Y$_prefix$C $_args $R"
                cache true "$_prefix $_args"
            else
                echo -e "\\n------------------\\n$C$($3)$R\\n------------------"
            fi
        else
            cache true "$_prefix $_args"
        fi
    ;;
    *)
        _args="${*:1}"; _prefix="(Info)";
        echo -e "\\n$B $_prefix $_args $R"
        cache true "$_prefix $_args"
    ;;
    esac
}

function cache {
    # Write given msg true/false to _cacheFile
    sed -i.tmp "4s#.*#${1}#" "$_cacheFile"
    sed -i.tmp "5s#.*#${2}#" "$_cacheFile"
}

### CACHE LEGEND / HANDLER
#
# line 1 : Minecraft version of the last successful Spigot build (example: 26.4)
# line 2 : Spigot build number (example: 4672)
# line 3 : Installed BuildTools build number (example: 203)
# line 4 : Shell script last-run state (example: true|false)
# line 5 : Shell script state message (example: Build successful)
#
# At any time the cache txt file can be renamed,
# or deleted. If it's not found it will create one.
# A fresh cache uses build numbers of 0 to force a download and build.
#
###

if [ -f "$_cacheFile" ]; then
    # success // There's an existing cache
    _output debug "Found an existing _cacheFile '$_cacheFile'."
    _output debug 1 "cat $_cacheFile"
else
    # failure // File was never made, or manually deleted. Let's create a new one.
cat <<- EOF > "$_cacheFile"
unknown
0
0
true
Never
EOF
    _output debug "Found no existing cache: '$_cacheFile', created with defaults:"
    _output debug 1 "cat $_cacheFile"
fi

# At this point we have an old or a new cache file, adding them to variables
_cacheMcBuild=$(sed '1q;d' "$_cacheFile")
_cacheSpBuild=$(sed '2q;d' "$_cacheFile")
_cacheBtBuild=$(sed '3q;d' "$_cacheFile")

function binExists() { type "$1">/dev/null 2>&1; }
function binDetails() { 
    _cmd="$_"; _cmd="$_cmd";
    _cmdpath=$(command -V "$_cmd" | awk '{print $3}')
    if [ "$_cmd" == "java" ]; then
        _cmdversion=$($_cmd -version 2>&1 | awk -F '"' '/version/ {print $2}')
    else
        _cmdversion=$($_cmd --version | perl -pe 'if(($v)=/([0-9]+([.][0-9]+)+)/){print"$v\n";exit}$_=""')
    fi
    _output debug "cmd: $_cmd, path: $_cmdpath, version: $_cmdversion"
}

#prerequisites

[ "$EUID" -eq 0 ] && _output oops "*!* This script should not be run using sudo, or as the root user!"

if binExists "git"; then
    binDetails "$_"
else
    _output oops "$_ was not found, please install it for this operating system \\n -> https://www.digitalocean.com/community/tutorials/how-to-contribute-to-open-source-getting-started-with-git"
fi

### SELECT THE SPIGOT REVISION

function check_for_newer_revision {
    local revisions newestRevision requestedRelease newestInfo reply
    if ! revisions=$(published_revisions) || [ -z "$revisions" ]; then
        _output "Could not check for newer Spigot revisions at $_spigotVersionsUrl/. Continuing with $_revision."
        return
    fi
    newestRevision="${revisions%%$'\n'*}"

    if [ "$_revision" != latest ]; then
        requestedRelease="${_revision%%-*}"
        [ "$newestRevision" != "$_revision" ] || return
        [[ $(printf '%s\n' "$requestedRelease" "$newestRevision" | LC_ALL=C sort -V | tail -n 1) == "$newestRevision" ]] || return
    fi

    if ! newestInfo=$(spigot_revision_info "$newestRevision"); then
        _output "Could not verify Spigot $newestRevision. Continuing with $_revision."
        return
    fi
    [ "${newestInfo%% *}" != "${_revisionInfo%% *}" ] || return

    if [ "$_revision" = latest ]; then
        _output "Spigot $newestRevision is also available. Staying on the latest stable build. Use --rev $newestRevision to select it."
        return
    fi

    _output "Newer Spigot revision $newestRevision is available."
    if [ "$_automatic" = true ] ||
        { [ -t 0 ] && read -r -p "Build $newestRevision instead of $_revision? [y/N] " reply && [[ $reply =~ ^([yY]|[yY][eE][sS])$ ]]; }; then
        _revision="$newestRevision"
        _revisionInfo="$newestInfo"
    fi
}

_revisionInfo=$(spigot_revision_info "$_revision") ||
    _output oops "Could not verify Spigot revision $_revision at $_spigotVersionsUrl/$_revision.json."
check_for_newer_revision
read -r _currentSpBuild _minJavaVersion _maxJavaVersion <<< "$_revisionInfo"

# Stable and named aliases can point to the same build and produce a concrete versioned JAR.
if [[ $_cacheMcBuild =~ $_revisionPattern && -s "$_dirBase/spigot-$_cacheMcBuild.jar" ]] &&
    { [ "$_currentSpBuild" = "$_cacheSpBuild" ] ||
        { [[ $_revision == "$_cacheMcBuild" && $_currentSpBuild =~ ^[0-9]+$ && $_cacheSpBuild =~ ^[0-9]+$ ]] &&
            [ "$_currentSpBuild" -lt "$_cacheSpBuild" ]; }; }; then
    _output okay "Spigot $_cacheMcBuild build $_cacheSpBuild is already installed."
fi
if [ "$_revision" = latest ]; then
    _output "Selected latest stable Spigot build $_currentSpBuild."
else
    _output "Selected Spigot $_revision build $_currentSpBuild."
fi

function compatible_java_home {
    local javaSettings javaVersion javaHome
    javaSettings=$("$1" -XshowSettings:properties -version 2>&1) || return 1
    javaVersion=$(sed -n 's/^[[:space:]]*java\.specification\.version = //p' <<< "$javaSettings")
    javaVersion="${javaVersion#1.}"
    [[ $javaVersion =~ ^[0-9]+$ ]] || return 1
    [ "$javaVersion" -ge "$_minJavaVersion" ] && [ "$javaVersion" -le "$_maxJavaVersion" ] || return 1

    javaHome=$(sed -n 's/^[[:space:]]*java\.home = //p' <<< "$javaSettings")
    if [[ $javaHome == */jre && -x "${javaHome%/jre}/bin/javac" ]]; then
        javaHome="${javaHome%/jre}"
    fi
    [ -n "$javaHome" ] && [ -x "$javaHome/bin/java" ] && [ -x "$javaHome/bin/javac" ] || return 1
    printf '%s\n' "$javaHome"
}

function find_build_java {
    local candidate home version
    if [ -n "$_javaBin" ]; then
        candidate=$(command -v "$_javaBin") || return 1
        compatible_java_home "$candidate"
        return
    fi

    if [ -n "${JAVA_HOME:-}" ] && compatible_java_home "$JAVA_HOME/bin/java"; then
        return 0
    fi
    if candidate=$(command -v java) && compatible_java_home "$candidate"; then
        return 0
    fi
    if [ -x /usr/libexec/java_home ]; then
        for ((version = _maxJavaVersion; version >= _minJavaVersion; version--)); do
            home=$(/usr/libexec/java_home -F -v "$version" 2>/dev/null) || continue
            compatible_java_home "$home/bin/java" && return 0
        done
    else
        for candidate in /usr/lib/jvm/*/bin/java; do
            [ -x "$candidate" ] && compatible_java_home "$candidate" && return 0
        done
    fi
    return 1
}

_buildJavaHome=$(find_build_java) ||
    _output oops "Spigot $_revision needs an installed JDK from Java $_minJavaVersion through $_maxJavaVersion. Set JAVA_HOME or _javaBin to a compatible JDK."
export JAVA_HOME="$_buildJavaHome"
export PATH="$JAVA_HOME/bin:$PATH"
_javaBin="$JAVA_HOME/bin/java"
_output debug "Using $_javaBin for Spigot $_revision (Java $_minJavaVersion through $_maxJavaVersion)."

_jsonData=$($_jsonGet "$_jsonBtUrl") || _output oops "Failed to get the latest BuildTools release from $_jsonBtUrl."
_buildToolsTagPattern='"tag_name"[[:space:]]*:[[:space:]]*"(build/b([0-9]+))"'
if [[ $_jsonData =~ $_buildToolsTagPattern ]]; then
    _jarBtUrl="$_buildToolsReleases/download/${BASH_REMATCH[1]}/$_jarBuildtools"
    _currentBtBuild="${BASH_REMATCH[2]}"
else
    _output oops "Missing BuildTools release tag in $_jsonBtUrl."
fi

if [ "$_currentBtBuild" != "$_cacheBtBuild" ] || [ ! -s "$_jarBuildtoolsPath" ]; then
    _output debug "Downloading BuildTools build $_currentBtBuild."
    mkdir -p "$_dirBuildtools" || _output oops "Could not create $_dirBuildtools."
    _jarBuildtoolsDownload="$_jarBuildtoolsPath.download"
    if ! $_jarDownload "$_jarBuildtoolsDownload" "$_jarBtUrl" || [ ! -s "$_jarBuildtoolsDownload" ]; then
        rm -f "$_jarBuildtoolsDownload"
        _output oops "Download of $_jarBtUrl failed."
    fi
    mv -f "$_jarBuildtoolsDownload" "$_jarBuildtoolsPath" || _output oops "Could not install $_jarBuildtools."
    sed -i.tmp "3s#.*#${_currentBtBuild}#" "$_cacheFile" || _output oops "Could not record the BuildTools build."
else
    _output debug "BuildTools build $_currentBtBuild is already downloaded."
fi

function read_server_port {
    perl -e '
        my %escapes = (t => "\t", r => "\r", n => "\n", f => "\f");
        sub decode_property {
            my ($text) = @_;
            $text =~ s{\\(?:u([0-9a-fA-F]{4})|(u)|(.))}{
                defined($1) ? chr(hex($1)) :
                defined($2) ? die("Invalid Unicode escape in server.properties\n") :
                $escapes{$3} // $3
            }gse;
            return $text;
        }

        open my $properties, "<", $ARGV[0] or die "$ARGV[0]: $!\n";
        local $/;
        my $contents = <$properties> // "";
        my ($port, $entry, $continued) = (25565, "", 0);

        # Java properties allow continued lines, escaped keys, and duplicate keys.
        for my $line (split /\r\n?|\n/, "$contents\n", -1) {
            $line =~ s/\A[ \t\f]+//;
            next if !$continued && ($line eq "" || $line =~ /\A[#!]/);
            $entry .= $line;
            my ($slashes) = $entry =~ /(\\+)\z/;
            $continued = defined($slashes) && length($slashes) % 2;
            if ($continued) {
                chop $entry;
                next;
            }
            my ($key, $value) = $entry =~ /\A((?:\\.|[^\\ \t\f:=])*)[ \t\f]*(?:[:=][ \t\f]*)?(.*)\z/s;
            $port = decode_property($value) if decode_property($key) eq "server-port";
            $entry = "";
        }

        exit 1 unless $port =~ /\A\+?[0-9]+\z/ && $port >= 1 && $port <= 65535;
        printf "%d\n", $port;
    ' -- "$1"
}

function check_server_idle {
    local properties="$_dirBase/server.properties" port listeners status
    [[ -e "$properties" || -L "$properties" ]] || return 0
    if [ ! -f "$properties" ] || ! port=$(read_server_port "$properties"); then
        _output oops "Could not read a valid server-port from $properties. Use a port from 1 through 65535."
    fi

    if [ "$(uname -s)" = Linux ] && command -v ss >/dev/null; then
        if ! listeners=$(LC_ALL=C ss -H -ltn "sport = :$port" 2>&1) ||
            [[ -n "$listeners" && $listeners != LISTEN* ]]; then
            printf '%s\n' "$listeners" >&2
            _output oops "Could not inspect TCP port $port with ss."
        fi
    else
        if listeners=$(LC_ALL=C lsof -nP -a "-iTCP:$port" -sTCP:LISTEN 2>&1); then
            [ -n "$listeners" ] || _output oops "lsof returned no socket data for TCP port $port."
        else
            status=$?
            # lsof exits 1 with no output when there are no matching sockets.
            if [ "$status" -ne 1 ] || [ -n "$listeners" ]; then
                printf '%s\n' "$listeners" >&2
                _output oops "Could not inspect TCP port $port with lsof."
            fi
        fi
    fi

    if [ -n "$listeners" ]; then
        _output oops "TCP port $port has a listener. Stop the server before building or replacing its JAR."
    fi
}

check_server_idle

_output debug "Building Spigot revision $_revision. This can take a while."
cd "$_dirBuildtools" || _output oops "Could not change to $_dirBuildtools"
_buildOutput=$(mktemp -d "${_dirBuildtools}output.XXXXXX") || _output oops "Could not create a temporary output directory."
trap 'rm -rf -- "$_buildOutput"' EXIT
_buildArgs=(-jar "$_jarBuildtools" --rev "$_revision" --output-dir "$_buildOutput")
if [ "$_verboseOutput" == true ]; then
    "$_javaBin" $_javaMemory $_javaParams "${_buildArgs[@]}" || _output oops "BuildTools failed for revision $_revision."
else
    "$_javaBin" $_javaMemory $_javaParams "${_buildArgs[@]}" > /dev/null 2>&1 ||
        _output oops "BuildTools failed for revision $_revision. See BuildTools/BuildTools.log.txt."
fi

_builtJars=("$_buildOutput"/spigot-*.jar)
if [ "${#_builtJars[@]}" -ne 1 ] || [ ! -s "${_builtJars[0]}" ]; then
    _output oops "Expected one Spigot JAR from BuildTools for revision $_revision."
fi
_jarSpigot="${_builtJars[0]##*/}"
_builtVersion="${_jarSpigot#spigot-}"
_builtVersion="${_builtVersion%.jar}"
[[ $_builtVersion =~ $_revisionPattern ]] || _output oops "BuildTools returned an unexpected JAR name $_jarSpigot."
_jarSpigotExisting="$_dirBase/$_jarSpigot"
_jarSpigotBackup="$_dirBase/spigot-$_builtVersion._jar"
_pendingBackup=""

if [ -f "$_jarSpigotExisting" ]; then
    _pendingBackup="$_buildOutput/previous-spigot.jar"
    cp -p "$_jarSpigotExisting" "$_pendingBackup" || _output oops "Backup of $_jarSpigot failed."
fi

check_server_idle
if [ -n "$_pendingBackup" ]; then
    _output debug "Backing up the installed $_jarSpigot."
    mv -f "$_pendingBackup" "$_jarSpigotBackup" || _output oops "Could not save the backup of $_jarSpigot."
fi
mv -f "${_builtJars[0]}" "$_jarSpigotExisting" || _output oops "Could not install $_jarSpigot."
sed -i.tmp -e "1s#.*#${_builtVersion}#" -e "2s#.*#${_currentSpBuild}#" "$_cacheFile" ||
    _output oops "Could not record the Spigot build."

cd "$_dirBase" || _output oops "Failed; Could not change to $_dirBase. Quitting!"

ls -lh "$_jarSpigot" || _output oops "Failed; Could not list '$_jarSpigot'. Quitting!"
pwd

# We are done, let's get outtah here
_output okay "That's it, we're done!"

#EOF Copyright (c) 1977-2026 - Floris Fiedeldij Dop - https://scripts.1moreblock.com
