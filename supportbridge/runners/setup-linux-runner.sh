#!/usr/bin/env bash
# Turn a fresh Ubuntu 22.04/24.04 VM into the SupportBridge Linux build runner
# (Android APKs + the flutter-rust bridge), registered to the fork as a
# GitHub self-hosted runner with the label "supportbridge-linux".
#
# Run as root on the *build VM* (never on the Coolify host):
#   sudo bash setup-linux-runner.sh https://github.com/TechSlideITS/rustdesk <RUNNER_TOKEN>
#
# RUNNER_TOKEN: fork -> Settings -> Actions -> Runners -> New self-hosted runner
# -> copy the value after "--token" (valid for 1 hour).
#
# Safe to re-run: every step checks before it changes anything.
set -euo pipefail

REPO_URL="${1:?usage: $0 <repo-url> <runner-token>}"
TOKEN="${2:?usage: $0 <repo-url> <runner-token>}"
RUNNER_USER=ghrunner
RUNNER_DIR=/home/$RUNNER_USER/actions-runner
LABEL=supportbridge-linux
ANDROID_SDK=/usr/local/lib/android/sdk      # path the RustDesk workflow expects
ANDROID_CMDLINE_TOOLS=11076708              # commandlinetools-linux-<n>_latest.zip
ANDROID_PLATFORM="platforms;android-36"     # compileSdkVersion 36 in RustDesk 1.5.5
ANDROID_BUILD_TOOLS="build-tools;36.0.0"

[[ $EUID -eq 0 ]] || { echo "run as root (sudo)"; exit 1; }
. /etc/os-release
[[ "$ID" == "ubuntu" ]] || echo "WARNING: tested on Ubuntu 22.04/24.04; this is $PRETTY_NAME"

echo "== 1/6 base packages"
export DEBIAN_FRONTEND=noninteractive
apt-get update -q
apt-get install -y -q curl git jq unzip zip xz-utils tar sudo ca-certificates \
  build-essential python3 python3-pip openjdk-17-jdk-headless

echo "== 2/6 runner user with passwordless sudo (the RustDesk jobs run 'sudo apt-get')"
id "$RUNNER_USER" &>/dev/null || useradd -m -s /bin/bash "$RUNNER_USER"
echo "$RUNNER_USER ALL=(ALL) NOPASSWD:ALL" > /etc/sudoers.d/90-$RUNNER_USER
chmod 440 /etc/sudoers.d/90-$RUNNER_USER

echo "== 3/6 Android SDK at $ANDROID_SDK"
if [[ ! -x $ANDROID_SDK/cmdline-tools/latest/bin/sdkmanager ]]; then
  mkdir -p $ANDROID_SDK/cmdline-tools
  tmp=$(mktemp -d)
  curl -fsSL -o "$tmp/clt.zip" "https://dl.google.com/android/repository/commandlinetools-linux-${ANDROID_CMDLINE_TOOLS}_latest.zip"
  unzip -q "$tmp/clt.zip" -d "$tmp"
  rm -rf $ANDROID_SDK/cmdline-tools/latest
  mv "$tmp/cmdline-tools" $ANDROID_SDK/cmdline-tools/latest
  rm -rf "$tmp"
fi
SDKM=$ANDROID_SDK/cmdline-tools/latest/bin/sdkmanager
yes | $SDKM --sdk_root=$ANDROID_SDK --licenses >/dev/null || true
$SDKM --sdk_root=$ANDROID_SDK "platform-tools" "$ANDROID_PLATFORM" "$ANDROID_BUILD_TOOLS" >/dev/null
chown -R $RUNNER_USER:$RUNNER_USER /usr/local/lib/android

echo "== 4/6 folders the workflow writes to"
mkdir -p /opt/artifacts /opt/hostedtoolcache
chown -R $RUNNER_USER:$RUNNER_USER /opt/artifacts /opt/hostedtoolcache

echo "== 5/6 GitHub Actions runner"
if [[ ! -x $RUNNER_DIR/config.sh ]]; then
  ver=$(curl -fsSL https://api.github.com/repos/actions/runner/releases/latest | jq -r .tag_name | sed 's/^v//')
  sudo -u $RUNNER_USER mkdir -p $RUNNER_DIR
  curl -fsSL -o /tmp/runner.tgz "https://github.com/actions/runner/releases/download/v${ver}/actions-runner-linux-x64-${ver}.tar.gz"
  sudo -u $RUNNER_USER tar xzf /tmp/runner.tgz -C $RUNNER_DIR
  rm -f /tmp/runner.tgz
  "$RUNNER_DIR/bin/installdependencies.sh"
fi
# Environment the jobs see (same names/paths as GitHub's Ubuntu images).
cat > $RUNNER_DIR/.env <<EOF
LANG=C.UTF-8
ANDROID_HOME=$ANDROID_SDK
ANDROID_SDK_ROOT=$ANDROID_SDK
JAVA_HOME=/usr/lib/jvm/java-17-openjdk-amd64
RUNNER_TOOL_CACHE=/opt/hostedtoolcache
AGENT_TOOLSDIRECTORY=/opt/hostedtoolcache
EOF
chown $RUNNER_USER:$RUNNER_USER $RUNNER_DIR/.env

echo "== 6/6 register + start as a service"
cd $RUNNER_DIR
if [[ ! -f .runner ]]; then
  sudo -u $RUNNER_USER ./config.sh --unattended --replace \
    --url "$REPO_URL" --token "$TOKEN" \
    --name "$(hostname)-sb-linux" --labels "$LABEL" --work _work
fi
./svc.sh install $RUNNER_USER >/dev/null 2>&1 || true
./svc.sh start
./svc.sh status | head -5

echo
echo "Done. The runner should show as Idle under fork -> Settings -> Actions -> Runners"
echo "with labels: self-hosted, Linux, X64, $LABEL"
