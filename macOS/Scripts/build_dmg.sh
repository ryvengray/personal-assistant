#!/bin/zsh
# Build a local-installable macOS disk image (Universal: arm64 + x86_64 by default).
# Signs PAS.app with the configured local Apple Development / Developer ID
# identity when available so macOS Accessibility (TCC) permissions persist
# across rebuilds instead of breaking on every new ad-hoc cdhash.

set -euo pipefail

script_dir="${0:A:h}"
project_root="${script_dir:h:h}"
macos_dir="${project_root}/macOS"
output_dir="${project_root}/dist"
target_archs="${TARGET_ARCHS:-arm64 x86_64}"
staging_dir="$(mktemp -d /private/tmp/personal-assistant-dmg.XXXXXX)"
derived_data="${staging_dir}/DerivedData"
app_path="${derived_data}/Build/Products/Release/PAS.app"
dmg_path="${output_dir}/PAS.dmg"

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

# Detect whether a usable code-signing identity exists in the keychain.
# Unsigned / ad-hoc builds bind TCC Accessibility permission to a per-build
# cdhash, causing macOS to reject auto-paste after every DMG update.
valid_identities="$(security find-identity -v -p codesigning 2>/dev/null | grep -v 'CSSMERR_TP_CERT_REVOKED' | grep -E '^\s*[0-9]+\)' || true)"

xcode_sign_args=()
if [[ -n "${SIGN_IDENTITY:-}" ]]; then
  xcode_sign_args+=(CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="${SIGN_IDENTITY}")
elif [[ -n "${valid_identities}" ]]; then
  # Let Xcode Automatic signing use the project's DEVELOPMENT_TEAM + Apple Development identity.
  xcode_sign_args+=()
else
  print -u2 "警告：未检测到可用的代码签名证书，将构建未签名版本（每次更新安装后都需要重新在“辅助功能”中移除并重新添加 PAS）。"
  xcode_sign_args+=(CODE_SIGNING_ALLOWED=NO)
fi

xcode_spm_args=()
if [[ -n "${SPM_CACHE_DIR:-}" ]]; then
  xcode_spm_args+=(-clonedSourcePackagesDirPath "${SPM_CACHE_DIR}")
fi

xcodebuild \
  -project "${macos_dir}/PersonalAssistant.xcodeproj" \
  -scheme PersonalAssistant \
  -configuration Release \
  -destination 'generic/platform=macOS' \
  -derivedDataPath "${derived_data}" \
  "${xcode_spm_args[@]}" \
  ARCHS="${target_archs}" \
  ONLY_ACTIVE_ARCH=NO \
  build "${xcode_sign_args[@]}"

if [[ ! -d "${app_path}" ]]; then
  print -u2 "构建完成但未找到 PAS.app。"
  exit 1
fi

if ! otool -l "${app_path}/Contents/MacOS/PAS" | grep -F '@executable_path/../Frameworks' >/dev/null; then
  print -u2 "错误：PAS 可执行文件缺少 @executable_path/../Frameworks rpath，运行时将无法加载 Sparkle.framework。"
  exit 1
fi

app_binary="${app_path}/Contents/MacOS/PAS"
built_archs="$(lipo -archs "${app_binary}")"
print "已构建架构：${built_archs}"
for req_arch in ${=target_archs}; do
  if [[ " ${built_archs} " != *" ${req_arch} "* ]]; then
    print -u2 "错误：PAS 二进制缺少目标架构 ${req_arch}（实际：${built_archs}）。"
    exit 1
  fi
done

if [[ -n "${SIGN_IDENTITY:-}" || -n "${valid_identities}" ]]; then
  codesign --verify --deep --strict "${app_path}"
  sig_info="$(codesign -dvv -r- "${app_path}" 2>&1)"
  if print -r -- "${sig_info}" | grep -q 'Signature=adhoc'; then
    print -u2 "错误：PAS.app 仍为 ad-hoc 签名，辅助功能权限会在下次更新时失效。"
    print -u2 "${sig_info}"
    exit 1
  fi
  print "代码签名校验通过："
  print -r -- "${sig_info}" | grep -E '^(Authority=|TeamIdentifier=|Identifier=|# designated)'
fi

mkdir -p "${staging_dir}/Personal Assistant"
ditto "${app_path}" "${staging_dir}/Personal Assistant/PAS.app"
ln -s /Applications "${staging_dir}/Personal Assistant/应用程序"

hdiutil create \
  -volname "Personal Assistant" \
  -srcfolder "${staging_dir}/Personal Assistant" \
  -format UDZO \
  -ov "${dmg_path}"

print "已创建安装包：${dmg_path}"
