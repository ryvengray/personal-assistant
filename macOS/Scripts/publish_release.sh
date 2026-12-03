#!/bin/zsh
# Bump macOS app version, build PAS.dmg, sign it with Sparkle EdDSA key,
# generate appcast.xml, publish a GitHub Release to
# ryvengray/personal-assistant-releases, and commit & push the version bump.

set -euo pipefail

script_dir="${0:A:h}"
project_root="${script_dir:h:h}"
macos_dir="${project_root}/macOS"
pbxproj_rel="macOS/PersonalAssistant.xcodeproj/project.pbxproj"
pbxproj_path="${project_root}/${pbxproj_rel}"
dist_dir="${project_root}/dist"

REPO="${RELEASE_REPO:-ryvengray/personal-assistant-releases}"
SPARKLE_ACCOUNT="${SPARKLE_ACCOUNT:-personal-assistant}"
SPM_CACHE_DIR="${SPM_CACHE_DIR:-/tmp/pas-spm}"
RELEASE_NOTES="${RELEASE_NOTES:-}"
BUMP_TYPE="patch"
AUTO_PUSH=1

usage() {
  cat <<EOF
用法：./macOS/Scripts/publish_release.sh [选项]

选项：
  --patch                 修复版本递增（最后一位 +1，默认，例如 1.0.0 -> 1.0.1）
  --minor                 小版本递增（中间位 +1，例如 1.0.1 -> 1.1.0）
  --major                 大版本递增（第一位 +1，例如 1.1.0 -> 2.0.0）
  --bump <type>           指定递增类型：major | minor | patch | none（默认 patch）
  --no-bump               不递增版本号，也不自动 commit / push
  --no-push               发布成功后仅 commit，不执行 git push
  --notes <text>          GitHub Release 说明
  --repo <owner/repo>     目标发布仓库（默认 ${REPO}）
  -h, --help              显示帮助
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --major)
      BUMP_TYPE="major"
      shift
      ;;
    --minor)
      BUMP_TYPE="minor"
      shift
      ;;
    --patch)
      BUMP_TYPE="patch"
      shift
      ;;
    --no-bump)
      BUMP_TYPE="none"
      shift
      ;;
    --bump)
      BUMP_TYPE="${2:-}"
      if [[ "${BUMP_TYPE}" != "major" && "${BUMP_TYPE}" != "minor" && "${BUMP_TYPE}" != "patch" && "${BUMP_TYPE}" != "none" ]]; then
        print -u2 "错误：--bump 仅支持 major、minor、patch 或 none（当前：${BUMP_TYPE}）。"
        exit 1
      fi
      shift 2
      ;;
    --no-push)
      AUTO_PUSH=0
      shift
      ;;
    --notes)
      RELEASE_NOTES="${2:-}"
      shift 2
      ;;
    --repo)
      REPO="${2:-}"
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      print -u2 "未知参数：$1"
      usage >&2
      exit 1
      ;;
  esac
done

work_dir="$(mktemp -d /private/tmp/pas-release.XXXXXX)"
mount_dir="${work_dir}/mount"
pbxproj_backup="${work_dir}/project.pbxproj.bak"
mkdir -p "${mount_dir}"

version_bumped=0
publish_succeeded=0
mounted=0

cleanup() {
  if [[ "${mounted}" -eq 1 ]]; then
    hdiutil detach "${mount_dir}" -quiet >/dev/null 2>&1 || true
  fi
  if [[ "${version_bumped}" -eq 1 && "${publish_succeeded}" -eq 0 && -f "${pbxproj_backup}" ]]; then
    cp -f "${pbxproj_backup}" "${pbxproj_path}"
    print -u2 "发布未完成，已回滚 ${pbxproj_rel} 的版本号修改。"
  fi
  rm -rf "${work_dir}"
}
trap cleanup EXIT

if [[ "${BUMP_TYPE}" != "none" ]]; then
  if [[ -n "$(git -C "${project_root}" status --porcelain -- "${pbxproj_rel}")" ]]; then
    print -u2 "错误：${pbxproj_rel} 存在未提交的修改，请先提交或暂存后再执行发布。"
    exit 1
  fi

  current_short="$(grep -m1 -E 'MARKETING_VERSION = [^;]+;' "${pbxproj_path}" | sed -E 's/.*MARKETING_VERSION = ([^;]+);.*/\1/' | tr -d '\r ')"
  current_build="$(grep -m1 -E 'CURRENT_PROJECT_VERSION = [^;]+;' "${pbxproj_path}" | sed -E 's/.*CURRENT_PROJECT_VERSION = ([^;]+);.*/\1/' | tr -d '\r ')"

  if [[ ! "${current_short}" =~ ^[0-9]+\.[0-9]+(\.[0-9]+)?$ ]]; then
    print -u2 "错误：无法解析当前 MARKETING_VERSION（${current_short}），期望格式如 1.0.0。"
    exit 1
  fi
  if [[ ! "${current_build}" =~ ^[0-9]+$ ]]; then
    print -u2 "错误：无法解析当前 CURRENT_PROJECT_VERSION（${current_build}），期望整数。"
    exit 1
  fi

  IFS='.' read -r ver_major ver_minor ver_patch <<< "${current_short}"
  ver_patch="${ver_patch:-0}"

  case "${BUMP_TYPE}" in
    major)
      ver_major=$((ver_major + 1))
      ver_minor=0
      ver_patch=0
      ;;
    minor)
      ver_minor=$((ver_minor + 1))
      ver_patch=0
      ;;
    patch)
      ver_patch=$((ver_patch + 1))
      ;;
  esac

  next_short="${ver_major}.${ver_minor}.${ver_patch}"
  next_build=$((current_build + 1))

  cp -f "${pbxproj_path}" "${pbxproj_backup}"
  perl -i -pe "s/^(\\s*MARKETING_VERSION = )[^;]+;/\${1}${next_short};/; s/^(\\s*CURRENT_PROJECT_VERSION = )[^;]+;/\${1}${next_build};/" "${pbxproj_path}"
  version_bumped=1

  print "已自动递增版本（${BUMP_TYPE}）：${current_short} (${current_build}) -> ${next_short} (${next_build})"
fi

export SPM_CACHE_DIR
"${script_dir}/build_dmg.sh"

# Read version info from built DMG's PAS.app
hdiutil attach "${dist_dir}/PAS.dmg" -mountpoint "${mount_dir}" -nobrowse -quiet
mounted=1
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

publish_succeeded=1

print "发布完成：https://github.com/${REPO}/releases/tag/${tag}"
print "Appcast：https://github.com/${REPO}/releases/latest/download/appcast.xml"

if [[ "${version_bumped}" -eq 1 ]]; then
  git -C "${project_root}" add -- "${pbxproj_rel}"
  git -C "${project_root}" commit -m "chore(macos): bump version to ${tag} (${build_version})" -- "${pbxproj_rel}"
  if [[ "${AUTO_PUSH}" -eq 1 ]]; then
    git -C "${project_root}" push
    print "已自动提交并推送版本号更新：${tag} (${build_version})"
  else
    print "已自动提交版本号更新（已跳过 push）：${tag} (${build_version})"
  fi
fi
