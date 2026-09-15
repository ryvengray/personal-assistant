#!/bin/zsh
# Build a local-installable macOS disk image.
# This creates an unsigned, non-notarized DMG for the current machine.

set -euo pipefail

script_dir="${0:A:h}"
project_root="${script_dir:h:h}"
macos_dir="${project_root}/macOS"
output_dir="${project_root}/dist"
derived_data="${output_dir}/DerivedData"
app_path="${derived_data}/Build/Products/Release/PersonalAssistant.app"
dmg_path="${output_dir}/PersonalAssistant.dmg"
staging_dir="$(mktemp -d /private/tmp/personal-assistant-dmg.XXXXXX)"

cleanup() {
  rm -rf "${staging_dir}"
}
trap cleanup EXIT

if [[ ! -f "${macos_dir}/PersonalAssistant/Resources/dictionary.sqlite" ]]; then
  print -u2 "缺少离线词典：请先按 macOS/DICTIONARY.md 构建 dictionary.sqlite。"
  exit 1
fi

mkdir -p "${output_dir}"
rm -f "${dmg_path}"

xcodebuild \
  -project "${macos_dir}/PersonalAssistant.xcodeproj" \
  -scheme PersonalAssistant \
  -configuration Release \
  -derivedDataPath "${derived_data}" \
  build CODE_SIGNING_ALLOWED=NO

if [[ ! -d "${app_path}" ]]; then
  print -u2 "构建完成但未找到 PersonalAssistant.app。"
  exit 1
fi

mkdir -p "${staging_dir}/Personal Assistant"
ditto "${app_path}" "${staging_dir}/Personal Assistant/PersonalAssistant.app"
ln -s /Applications "${staging_dir}/Personal Assistant/应用程序"

hdiutil create \
  -volname "Personal Assistant" \
  -srcfolder "${staging_dir}/Personal Assistant" \
  -format UDZO \
  -ov "${dmg_path}"

print "已创建安装包：${dmg_path}"
