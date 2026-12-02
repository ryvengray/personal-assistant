#!/bin/zsh
# Build PAS.dmg, sign it with Sparkle EdDSA key, generate appcast.xml,
# and publish a GitHub Release to ryvengray/personal-assistant-releases.

set -euo pipefail

script_dir="${0:A:h}"
project_root="${script_dir:h:h}"
macos_dir="${project_root}/macOS"
dist_dir="${project_root}/dist"

REPO="${RELEASE_REPO:-ryvengray/personal-assistant-releases}"
SPARKLE_ACCOUNT="${SPARKLE_ACCOUNT:-personal-assistant}"
SPM_CACHE_DIR="${SPM_CACHE_DIR:-/tmp/pas-spm}"
RELEASE_NOTES="${RELEASE_NOTES:-}"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --notes)
      RELEASE_NOTES="${2:-}"
      shift 2
      ;;
    --repo)
      REPO="${2:-}"
      shift 2
      ;;
    *)
      print -u2 "未知参数：$1"
      exit 1
      ;;
  esac
done

export SPM_CACHE_DIR
"${script_dir}/build_dmg.sh"

# Read version info from built DMG's PAS.app
mount_dir="$(mktemp -d /private/tmp/pas-mount.XXXXXX)"
cleanup() {
  hdiutil detach "${mount_dir}" -quiet >/dev/null 2>&1 || true
  rm -rf "${mount_dir}"
}
trap cleanup EXIT

hdiutil attach "${dist_dir}/PAS.dmg" -mountpoint "${mount_dir}" -nobrowse -quiet
app_plist="${mount_dir}/PAS.app/Contents/Info.plist"
if [[ ! -f "${app_plist}" ]]; then
  print -u2 "错误：未在 DMG 中找到 PAS.app/Contents/Info.plist"
  exit 1
fi

short_version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "${app_plist}")"
build_version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "${app_plist}")"
min_os="$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' "${app_plist}" 2>/dev/null || echo "15.5")"
feed_url="$(/usr/libexec/PlistBuddy -c 'Print :SUFeedURL' "${app_plist}" 2>/dev/null || true)"
pub_key="$(/usr/libexec/PlistBuddy -c 'Print :SUPublicEDKey' "${app_plist}" 2>/dev/null || true)"

if [[ -z "${feed_url}" || -z "${pub_key}" ]]; then
  print -u2 "错误：PAS.app Info.plist 缺少 SUFeedURL 或 SUPublicEDKey。"
  exit 1
fi

tag="v${short_version}"
dmg_name="PAS-${tag}.dmg"
versioned_dmg="${dist_dir}/${dmg_name}"
cp -f "${dist_dir}/PAS.dmg" "${versioned_dmg}"

sign_update_bin="${SPM_CACHE_DIR}/artifacts/sparkle/Sparkle/bin/sign_update"
if [[ ! -x "${sign_update_bin}" ]]; then
  print -u2 "错误：未找到 Sparkle sign_update 工具：${sign_update_bin}"
  exit 1
fi

sig_output="$("${sign_update_bin}" --account "${SPARKLE_ACCOUNT}" "${versioned_dmg}")"
ed_signature="$(print -r -- "${sig_output}" | sed -nE 's/.*sparkle:edSignature="([^"]+)".*/\1/p')"
dmg_length="$(print -r -- "${sig_output}" | sed -nE 's/.*length="([^"]+)".*/\1/p')"

if [[ -z "${ed_signature}" || -z "${dmg_length}" ]]; then
  print -u2 "错误：Sparkle 签名解析失败：${sig_output}"
  exit 1
fi

pub_date="$(LC_ALL=C date -u "+%a, %d %b %Y %H:%M:%S +0000")"
download_url="https://github.com/${REPO}/releases/download/${tag}/${dmg_name}"
appcast_path="${dist_dir}/appcast.xml"

cat > "${appcast_path}" <<EOF
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle" xmlns:dc="http://purl.org/dc/elements/1.1/">
  <channel>
    <title>PAS (Personal Assistant) Updates</title>
    <link>https://github.com/${REPO}/releases</link>
    <description>Personal Assistant macOS 自动更新源</description>
    <language>zh-CN</language>
    <item>
      <title>PAS ${tag}</title>
      <pubDate>${pub_date}</pubDate>
      <sparkle:version>${build_version}</sparkle:version>
      <sparkle:shortVersionString>${short_version}</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>${min_os}</sparkle:minimumSystemVersion>
      <enclosure
        url="${download_url}"
        length="${dmg_length}"
        type="application/octet-stream"
        sparkle:edSignature="${ed_signature}" />
    </item>
  </channel>
</rss>
EOF

print "已生成 appcast.xml：${appcast_path}"
print "  版本：${short_version} (${build_version})"
print "  下载地址：${download_url}"

notes_text="${RELEASE_NOTES:-PAS ${tag} (build ${build_version})}"

if gh release view "${tag}" --repo "${REPO}" >/dev/null 2>&1; then
  print "Release ${tag} 已存在，更新资产中…"
  gh release upload "${tag}" "${versioned_dmg}" "${appcast_path}" --repo "${REPO}" --clobber
else
  gh release create "${tag}" \
    "${versioned_dmg}" \
    "${appcast_path}" \
    --repo "${REPO}" \
    --title "PAS ${tag}" \
    --notes "${notes_text}"
fi

print "发布完成：https://github.com/${REPO}/releases/tag/${tag}"
print "Appcast：https://github.com/${REPO}/releases/latest/download/appcast.xml"
