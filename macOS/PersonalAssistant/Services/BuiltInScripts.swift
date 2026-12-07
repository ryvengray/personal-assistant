import Foundation

enum BuiltInScripts {
    static let all: [LocalScript] = [
        ipScript,
        portScript,
        portsScript,
        killScript,
        sysinfoScript,
        topcpuScript,
        diskScript,
        devcheckScript
    ]

    private static let ipScript = LocalScript(
        id: UUID(uuidString: "B1000000-0000-0000-0000-000000000001")!,
        path: "/builtin/ip.sh",
        addedAt: Date(timeIntervalSince1970: 0),
        isBuiltIn: true,
        summary: "查看本机局域网 IP、网关、DNS、代理状态与公网 IP 信息",
        keywords: ["ip", "lan", "wan", "network", "网络", "局域网", "公网"],
        builtInSource: ###"""
        #!/bin/bash
        set -u

        C_RESET=$'\033[0m'
        C_BOLD=$'\033[1m'
        C_DIM=$'\033[2m'
        C_RED=$'\033[31m'
        C_GREEN=$'\033[32m'
        C_YELLOW=$'\033[33m'
        C_BLUE=$'\033[34m'
        C_CYAN=$'\033[36m'

        echo "${C_BOLD}${C_CYAN}━━━ 局域网信息 (LAN) ━━━${C_RESET}"

        DEFAULT_IF=$(route -n get default 2>/dev/null | awk '/interface:/ {print $2; exit}')
        DEFAULT_GW=$(route -n get default 2>/dev/null | awk '/gateway:/ {print $2; exit}')
        HOST_NAME=$(scutil --get LocalHostName 2>/dev/null || hostname -s)

        printf "  ${C_DIM}%-14s${C_RESET} %s\n" "主机名" "${HOST_NAME}.local"

        FOUND_LAN=0
        while IFS='|' read -r port dev; do
            [ -z "$dev" ] && continue
            ip=$(ipconfig getifaddr "$dev" 2>/dev/null || true)
            if [ -n "$ip" ]; then
                FOUND_LAN=1
                tag=""
                if [ "$dev" = "$DEFAULT_IF" ]; then
                    tag=" ${C_YELLOW}★ 默认出口${C_RESET}"
                fi
                printf "  ${C_BLUE}%-14s${C_RESET} ${C_BOLD}${C_GREEN}%-16s${C_RESET} ${C_DIM}(%s)${C_RESET}%s\n" "$port" "$ip" "$dev" "$tag"
            fi
        done < <(networksetup -listallhardwareports 2>/dev/null | awk '
            /^Hardware Port:/ { sub(/^Hardware Port: /, ""); port=$0 }
            /^Device:/ { sub(/^Device: /, ""); print port "|" $0 }
        ')

        if [ "$FOUND_LAN" -eq 0 ]; then
            echo "  ${C_YELLOW}未检测到活跃的局域网 IPv4 地址${C_RESET}"
        fi

        if [ -n "$DEFAULT_GW" ]; then
            printf "  ${C_DIM}%-14s${C_RESET} %s\n" "默认网关" "$DEFAULT_GW"
        fi

        DNS_LIST=$(scutil --dns 2>/dev/null | awk '/nameserver\[[0-9]+\]/ {print $3}' | awk '!seen[$0]++' | head -n 4 | paste -sd ", " -)
        if [ -n "$DNS_LIST" ]; then
            printf "  ${C_DIM}%-14s${C_RESET} %s\n" "DNS 服务器" "$DNS_LIST"
        fi

        echo ""
        echo "${C_BOLD}${C_CYAN}━━━ 系统代理状态 ━━━${C_RESET}"
        PROXY_INFO=$(scutil --proxy 2>/dev/null)
        HTTP_EN=$(printf "%s\n" "$PROXY_INFO" | awk '/HTTPEnable/ {print $3; exit}')
        HTTPS_EN=$(printf "%s\n" "$PROXY_INFO" | awk '/HTTPSEnable/ {print $3; exit}')
        SOCKS_EN=$(printf "%s\n" "$PROXY_INFO" | awk '/SOCKSEnable/ {print $3; exit}')
        PROXY_FOUND=0
        if [ "$HTTP_EN" = "1" ]; then
            H_HOST=$(printf "%s\n" "$PROXY_INFO" | awk '/HTTPProxy/ {print $3; exit}')
            H_PORT=$(printf "%s\n" "$PROXY_INFO" | awk '/HTTPPort/ {print $3; exit}')
            printf "  ${C_YELLOW}HTTP 代理${C_RESET}      http://%s:%s\n" "$H_HOST" "$H_PORT"
            PROXY_FOUND=1
        fi
        if [ "$HTTPS_EN" = "1" ]; then
            S_HOST=$(printf "%s\n" "$PROXY_INFO" | awk '/HTTPSProxy/ {print $3; exit}')
            S_PORT=$(printf "%s\n" "$PROXY_INFO" | awk '/HTTPSPort/ {print $3; exit}')
            printf "  ${C_YELLOW}HTTPS 代理${C_RESET}     http://%s:%s\n" "$S_HOST" "$S_PORT"
            PROXY_FOUND=1
        fi
        if [ "$SOCKS_EN" = "1" ]; then
            K_HOST=$(printf "%s\n" "$PROXY_INFO" | awk '/SOCKSProxy/ {print $3; exit}')
            K_PORT=$(printf "%s\n" "$PROXY_INFO" | awk '/SOCKSPort/ {print $3; exit}')
            printf "  ${C_YELLOW}SOCKS 代理${C_RESET}     socks5://%s:%s\n" "$K_HOST" "$K_PORT"
            PROXY_FOUND=1
        fi
        if [ "$PROXY_FOUND" -eq 0 ]; then
            echo "  ${C_DIM}未开启系统代理${C_RESET}"
        fi

        echo ""
        echo "${C_BOLD}${C_CYAN}━━━ 公网信息 (WAN) ━━━${C_RESET}"
        echo "  ${C_DIM}正在查询公网 IP…${C_RESET}"

        extract_json_field() {
            local json="$1"
            local key="$2"
            printf "%s" "$json" | tr '\n' ' ' | sed -nE "s/.*\"${key}\"[[:space:]]*:[[:space:]]*\"([^\"]*)\".*/\1/p"
        }

        WAN_JSON=$(curl -fsS --max-time 4 https://ipinfo.io/json 2>/dev/null || true)
        WAN_IP=$(extract_json_field "$WAN_JSON" "ip")

        if [ -n "$WAN_IP" ]; then
            WAN_CITY=$(extract_json_field "$WAN_JSON" "city")
            WAN_REGION=$(extract_json_field "$WAN_JSON" "region")
            WAN_COUNTRY=$(extract_json_field "$WAN_JSON" "country")
            WAN_ORG=$(extract_json_field "$WAN_JSON" "org")
            printf "  ${C_BLUE}%-14s${C_RESET} ${C_BOLD}${C_GREEN}%s${C_RESET}\n" "公网 IP" "$WAN_IP"
            LOC="${WAN_COUNTRY}"
            [ -n "$WAN_REGION" ] && LOC="${LOC} · ${WAN_REGION}"
            [ -n "$WAN_CITY" ] && LOC="${LOC} · ${WAN_CITY}"
            [ -n "$LOC" ] && printf "  ${C_DIM}%-14s${C_RESET} %s\n" "归属地" "$LOC"
            [ -n "$WAN_ORG" ] && printf "  ${C_DIM}%-14s${C_RESET} %s\n" "运营商 / ASN" "$WAN_ORG"
        else
            IPIP_TEXT=$(curl -fsS --max-time 4 https://myip.ipip.net 2>/dev/null || true)
            if [ -n "$IPIP_TEXT" ]; then
                printf "  ${C_GREEN}%s${C_RESET}\n" "$IPIP_TEXT"
            else
                SIMPLE_IP=$(curl -fsS --max-time 4 https://ifconfig.me/ip 2>/dev/null || true)
                if [ -n "$SIMPLE_IP" ]; then
                    printf "  ${C_BLUE}%-14s${C_RESET} ${C_BOLD}${C_GREEN}%s${C_RESET}\n" "公网 IP" "$SIMPLE_IP"
                else
                    echo "  ${C_RED}公网 IP 查询失败（请检查网络连接）${C_RESET}"
                fi
            fi
        fi
        """###
    )

    private static let portsScript = LocalScript(
        id: UUID(uuidString: "B1000000-0000-0000-0000-000000000002")!,
        path: "/builtin/ports.sh",
        addedAt: Date(timeIntervalSince1970: 0),
        isBuiltIn: true,
        summary: "查看当前正在监听的 TCP 端口与对应进程 / PID",
        keywords: ["ports", "port", "listen", "lsof", "端口", "监听", "占用"],
        builtInSource: ###"""
        #!/bin/bash
        set -u

        C_RESET=$'\033[0m'
        C_BOLD=$'\033[1m'
        C_DIM=$'\033[2m'
        C_GREEN=$'\033[32m'
        C_YELLOW=$'\033[33m'
        C_BLUE=$'\033[34m'
        C_CYAN=$'\033[36m'

        echo "${C_BOLD}${C_CYAN}━━━ 本机监听端口 (TCP LISTEN) ━━━${C_RESET}"

        ROWS=$(lsof -nP -iTCP -sTCP:LISTEN 2>/dev/null | awk 'NR>1 {
            cmd=$1; pid=$2; name=$(NF-1);
            if (name !~ /:/) name=$NF;
            sub(/ \(LISTEN\)$/, "", name);
            n=split(name, parts, ":");
            port=parts[n];
            addr=substr(name, 1, length(name)-length(port)-1);
            if (port ~ /^[0-9]+$/) {
                key=port "|" pid "|" cmd "|" addr;
                if (!seen[key]++) print port "\t" pid "\t" cmd "\t" addr;
            }
        }' | sort -n -k1,1 -k2,2)

        if [ -z "$ROWS" ]; then
            echo "  ${C_DIM}当前用户没有监听中的 TCP 端口${C_RESET}"
            exit 0
        fi

        printf "  ${C_DIM}%-8s %-8s %-22s %s${C_RESET}\n" "PORT" "PID" "PROCESS" "BIND ADDRESS"
        echo "  ${C_DIM}──────────────────────────────────────────────────────────${C_RESET}"

        COUNT=0
        while IFS=$'\t' read -r port pid cmd addr; do
            COUNT=$((COUNT + 1))
            if [ "$addr" = "*" ] || [ "$addr" = "0.0.0.0" ] || [ "$addr" = "[::]" ]; then
                addr_color="${C_YELLOW}"
                addr_label="${addr} (全部网卡)"
            else
                addr_color="${C_DIM}"
                addr_label="$addr"
            fi
            printf "  ${C_BOLD}${C_CYAN}:%-7s${C_RESET} ${C_BLUE}%-8s${C_RESET} ${C_GREEN}%-22s${C_RESET} ${addr_color}%s${C_RESET}\n" \
                "$port" "$pid" "${cmd:0:21}" "$addr_label"
        done <<< "$ROWS"

        echo ""
        echo "${C_GREEN}✓ 共发现 ${COUNT} 个监听端口${C_RESET}"
        """###
    )

    private static let sysinfoScript = LocalScript(
        id: UUID(uuidString: "B1000000-0000-0000-0000-000000000003")!,
        path: "/builtin/sysinfo.sh",
        addedAt: Date(timeIntervalSince1970: 0),
        isBuiltIn: true,
        summary: "系统状态速览：CPU、内存、磁盘空间、电池状态与开机时长",
        keywords: ["sysinfo", "system", "cpu", "mem", "memory", "battery", "系统", "内存", "电池"],
        builtInSource: ###"""
        #!/bin/bash
        set -u

        C_RESET=$'\033[0m'
        C_BOLD=$'\033[1m'
        C_DIM=$'\033[2m'
        C_RED=$'\033[31m'
        C_GREEN=$'\033[32m'
        C_YELLOW=$'\033[33m'
        C_BLUE=$'\033[34m'
        C_CYAN=$'\033[36m'

        draw_bar() {
            local pct="$1"
            local width=20
            local filled=$(( pct * width / 100 ))
            [ "$filled" -gt "$width" ] && filled="$width"
            [ "$filled" -lt 0 ] && filled=0
            local empty=$(( width - filled ))
            local color="$C_GREEN"
            if [ "$pct" -ge 85 ]; then color="$C_RED"
            elif [ "$pct" -ge 65 ]; then color="$C_YELLOW"
            fi
            local bar=""
            local i
            for ((i=0; i<filled; i++)); do bar="${bar}█"; done
            for ((i=0; i<empty; i++)); do bar="${bar}░"; done
            printf "${color}%s${C_RESET} ${C_BOLD}%3d%%${C_RESET}" "$bar" "$pct"
        }

        echo "${C_BOLD}${C_CYAN}━━━ 系统概览 ━━━${C_RESET}"
        OS_NAME=$(sw_vers -productName 2>/dev/null)
        OS_VER=$(sw_vers -productVersion 2>/dev/null)
        OS_BUILD=$(sw_vers -buildVersion 2>/dev/null)
        CHIP=$(sysctl -n machdep.cpu.brand_string 2>/dev/null || uname -m)
        CORES=$(sysctl -n hw.ncpu 2>/dev/null)
        UPTIME_STR=$(uptime | sed -E 's/^.*up[[:space:]]+([^,]+(,[^,]+)?),[[:space:]]+[0-9]+ user.*$/\1/')

        printf "  ${C_DIM}%-12s${C_RESET} %s %s (%s)\n" "系统版本" "$OS_NAME" "$OS_VER" "$OS_BUILD"
        printf "  ${C_DIM}%-12s${C_RESET} %s (${CORES} 核)\n" "处理器" "$CHIP"
        printf "  ${C_DIM}%-12s${C_RESET} %s\n" "已运行" "$UPTIME_STR"

        echo ""
        echo "${C_BOLD}${C_CYAN}━━━ CPU 与负载 ━━━${C_RESET}"
        LOAD=$(sysctl -n vm.loadavg 2>/dev/null | tr -d '{}')
        CPU_LINE=$(top -l 1 -n 0 2>/dev/null | awk '/CPU usage:/ {print; exit}')
        CPU_USER=$(printf "%s" "$CPU_LINE" | awk '{print $3}' | tr -d '%')
        CPU_SYS=$(printf "%s" "$CPU_LINE" | awk '{print $5}' | tr -d '%')
        CPU_IDLE=$(printf "%s" "$CPU_LINE" | awk '{print $7}' | tr -d '%')
        CPU_USED_INT=$(awk -v u="${CPU_USER:-0}" -v s="${CPU_SYS:-0}" 'BEGIN { printf "%d", u + s + 0.5 }')

        printf "  ${C_BLUE}%-12s${C_RESET} " "CPU 使用"
        draw_bar "$CPU_USED_INT"
        printf "  ${C_DIM}(用户 ${CPU_USER:-0}%% · 系统 ${CPU_SYS:-0}%% · 空闲 ${CPU_IDLE:-0}%%)${C_RESET}\n"
        printf "  ${C_DIM}%-12s${C_RESET} %s ${C_DIM}(1m / 5m / 15m)${C_RESET}\n" "平均负载" "$LOAD"

        echo ""
        echo "${C_BOLD}${C_CYAN}━━━ 内存使用 ━━━${C_RESET}"
        TOTAL_BYTES=$(sysctl -n hw.memsize 2>/dev/null)
        PAGE_SIZE=$(sysctl -n hw.pagesize 2>/dev/null)
        VM=$(vm_stat 2>/dev/null)
        ACTIVE=$(printf "%s\n" "$VM" | awk '/Pages active:/ {gsub(/\./,"",$3); print $3}')
        WIRED=$(printf "%s\n" "$VM" | awk '/Pages wired down:/ {gsub(/\./,"",$4); print $4}')
        COMPRESSED=$(printf "%s\n" "$VM" | awk '/Pages occupied by compressor:/ {gsub(/\./,"",$5); print $5}')

        read -r USED_GB TOTAL_GB MEM_PCT <<< "$(awk -v total="$TOTAL_BYTES" -v ps="$PAGE_SIZE" \
            -v a="${ACTIVE:-0}" -v w="${WIRED:-0}" -v c="${COMPRESSED:-0}" 'BEGIN {
                used = (a + w + c) * ps;
                printf "%.1f %.1f %d", used/1073741824, total/1073741824, (used/total)*100 + 0.5;
            }')"
        printf "  ${C_BLUE}%-12s${C_RESET} " "已用内存"
        draw_bar "$MEM_PCT"
        printf "  ${C_DIM}(%s GB / %s GB)${C_RESET}\n" "$USED_GB" "$TOTAL_GB"

        echo ""
        echo "${C_BOLD}${C_CYAN}━━━ 磁盘空间 (/) ━━━${C_RESET}"
        read -r DISK_SIZE DISK_USED DISK_AVAIL DISK_PCT <<< "$(df -H / 2>/dev/null | awk 'NR==2 {gsub(/%/,"",$5); print $2, $3, $4, $5}')"
        printf "  ${C_BLUE}%-12s${C_RESET} " "系统卷"
        draw_bar "${DISK_PCT:-0}"
        printf "  ${C_DIM}(已用 %s · 可用 %s / 总计 %s)${C_RESET}\n" "$DISK_USED" "$DISK_AVAIL" "$DISK_SIZE"

        BATT=$(pmset -g batt 2>/dev/null | awk 'NR==2 {print}')
        if [ -n "$BATT" ]; then
            echo ""
            echo "${C_BOLD}${C_CYAN}━━━ 电池状态 ━━━${C_RESET}"
            BATT_PCT=$(printf "%s" "$BATT" | sed -nE 's/.*[[:space:]]([0-9]+)%.*/\1/p')
            BATT_STATUS=$(printf "%s" "$BATT" | awk -F';' '{gsub(/^[[:space:]]+/,"",$2); print $2}')
            BATT_REM=$(printf "%s" "$BATT" | awk -F';' '{gsub(/^[[:space:]]+/,"",$3); print $3}')
            CYCLES=$(ioreg -r -c AppleSmartBattery 2>/dev/null | awk '/"CycleCount" =/ {print $3; exit}')
            printf "  ${C_BLUE}%-12s${C_RESET} ${C_BOLD}${C_GREEN}%s%%${C_RESET}  %s" "电量" "${BATT_PCT:-?}" "$BATT_STATUS"
            [ -n "$BATT_REM" ] && printf " ${C_DIM}(%s)${C_RESET}" "$BATT_REM"
            echo ""
            [ -n "$CYCLES" ] && printf "  ${C_DIM}%-12s${C_RESET} %s 次\n" "循环计数" "$CYCLES"
        fi
        """###
    )

    private static let topcpuScript = LocalScript(
        id: UUID(uuidString: "B1000000-0000-0000-0000-000000000004")!,
        path: "/builtin/topcpu.sh",
        addedAt: Date(timeIntervalSince1970: 0),
        isBuiltIn: true,
        summary: "列出当前最耗 CPU 与最耗内存的 Top 10 进程",
        keywords: ["topcpu", "top", "cpu", "mem", "process", "进程", "卡顿", "发烫"],
        builtInSource: ###"""
        #!/bin/bash
        set -u

        C_RESET=$'\033[0m'
        C_BOLD=$'\033[1m'
        C_DIM=$'\033[2m'
        C_RED=$'\033[31m'
        C_GREEN=$'\033[32m'
        C_YELLOW=$'\033[33m'
        C_BLUE=$'\033[34m'
        C_CYAN=$'\033[36m'

        format_rss() {
            awk -v kb="$1" 'BEGIN {
                if (kb >= 1048576) printf "%.2f GB", kb/1048576;
                else printf "%.0f MB", kb/1024;
            }'
        }

        echo "${C_BOLD}${C_CYAN}━━━ CPU 占用 Top 10 ━━━${C_RESET}"
        printf "  ${C_DIM}%-8s %-8s %-10s %s${C_RESET}\n" "PID" "CPU%" "内存" "进程"
        echo "  ${C_DIM}──────────────────────────────────────────────────────────${C_RESET}"

        ps -Arco pid=,%cpu=,rss=,comm= | head -n 10 | while read -r pid cpu rss comm; do
            name=$(basename "$comm")
            mem_str=$(format_rss "$rss")
            cpu_int=$(awk -v c="$cpu" 'BEGIN { printf "%d", c + 0.5 }')
            if [ "$cpu_int" -ge 50 ]; then c_col="$C_RED"
            elif [ "$cpu_int" -ge 15 ]; then c_col="$C_YELLOW"
            else c_col="$C_GREEN"
            fi
            printf "  ${C_BLUE}%-8s${C_RESET} ${C_BOLD}${c_col}%6s%%${C_RESET}  ${C_DIM}%-10s${C_RESET} %s\n" \
                "$pid" "$cpu" "$mem_str" "$name"
        done

        echo ""
        echo "${C_BOLD}${C_CYAN}━━━ 内存占用 Top 10 ━━━${C_RESET}"
        printf "  ${C_DIM}%-8s %-10s %-8s %s${C_RESET}\n" "PID" "内存" "MEM%" "进程"
        echo "  ${C_DIM}──────────────────────────────────────────────────────────${C_RESET}"

        ps -Amco pid=,rss=,%mem=,comm= | head -n 10 | while read -r pid rss mem comm; do
            name=$(basename "$comm")
            mem_str=$(format_rss "$rss")
            if [ "$rss" -ge 1048576 ]; then m_col="$C_RED"
            elif [ "$rss" -ge 307200 ]; then m_col="$C_YELLOW"
            else m_col="$C_CYAN"
            fi
            printf "  ${C_BLUE}%-8s${C_RESET} ${C_BOLD}${m_col}%-10s${C_RESET} ${C_DIM}%5s%%${C_RESET}   %s\n" \
                "$pid" "$mem_str" "$mem" "$name"
        done
        """###
    )

    private static let diskScript = LocalScript(
        id: UUID(uuidString: "B1000000-0000-0000-0000-000000000005")!,
        path: "/builtin/disk.sh",
        addedAt: Date(timeIntervalSince1970: 0),
        isBuiltIn: true,
        summary: "统计磁盘剩余空间及 Xcode / Homebrew / npm / 下载等缓存体积",
        keywords: ["disk", "space", "cache", "storage", "磁盘", "空间", "缓存", "清理"],
        builtInSource: ###"""
        #!/bin/bash
        set -u

        C_RESET=$'\033[0m'
        C_BOLD=$'\033[1m'
        C_DIM=$'\033[2m'
        C_RED=$'\033[31m'
        C_GREEN=$'\033[32m'
        C_YELLOW=$'\033[33m'
        C_CYAN=$'\033[36m'

        echo "${C_BOLD}${C_CYAN}━━━ 磁盘空间概览 ━━━${C_RESET}"
        df -H / | awk -v bold="$C_BOLD" -v green="$C_GREEN" -v yellow="$C_YELLOW" -v red="$C_RED" -v dim="$C_DIM" -v reset="$C_RESET" '
            NR==2 {
                pct=$5; gsub(/%/,"",pct);
                col=green; if (pct+0 >= 85) col=red; else if (pct+0 >= 70) col=yellow;
                printf "  系统卷 (/)   总计 %s · 已用 %s · 可用 %s%s%s%s (%s%s%%%s)\n",
                    $2, $3, bold, green, $4, reset, col, pct, reset
            }
        '

        echo ""
        echo "${C_BOLD}${C_CYAN}━━━ 常见开发缓存与大目录（实时统计）━━━${C_RESET}"

        check_dir() {
            local label="$1"
            local dir="$2"
            [ -d "$dir" ] || return 0
            local kb
            kb=$(du -sk "$dir" 2>/dev/null | awk '{print $1}')
            [ -z "$kb" ] && return 0
            local human
            human=$(awk -v k="$kb" 'BEGIN {
                if (k >= 1048576) printf "%.2f GB", k/1048576;
                else if (k >= 1024) printf "%.1f MB", k/1024;
                else printf "%d KB", k;
            }')
            local col="$C_GREEN"
            if [ "$kb" -ge 5242880 ]; then col="$C_RED"
            elif [ "$kb" -ge 1048576 ]; then col="$C_YELLOW"
            fi
            local short_path="${dir/#$HOME/~}"
            printf "  ${C_BOLD}${col}%10s${C_RESET}  %-22s ${C_DIM}%s${C_RESET}\n" "$human" "$label" "$short_path"
        }

        check_dir "Xcode DerivedData" "$HOME/Library/Developer/Xcode/DerivedData"
        check_dir "Xcode Archives"    "$HOME/Library/Developer/Xcode/Archives"
        check_dir "Xcode Simulators"  "$HOME/Library/Developer/CoreSimulator/Devices"
        check_dir "Homebrew Cache"    "$HOME/Library/Caches/Homebrew"
        check_dir "npm Cache"         "$HOME/.npm"
        check_dir "pnpm Store"        "$HOME/Library/pnpm/store"
        check_dir "Yarn Cache"        "$HOME/Library/Caches/Yarn"
        check_dir "pip Cache"         "$HOME/Library/Caches/pip"
        check_dir "Gradle Cache"      "$HOME/.gradle/caches"
        check_dir "Maven Repo"        "$HOME/.m2/repository"
        check_dir "Cargo Cache"       "$HOME/.cargo"
        check_dir "Go Mod Cache"      "$HOME/go/pkg/mod"
        check_dir "Docker Data"       "$HOME/Library/Containers/com.docker.docker/Data"
        check_dir "下载目录"           "$HOME/Downloads"
        check_dir "废纸篓"             "$HOME/.Trash"

        echo ""
        echo "${C_GREEN}✓ 目录统计完成（仅查看，未删除任何文件）${C_RESET}"
        """###
    )

    private static let devcheckScript = LocalScript(
        id: UUID(uuidString: "B1000000-0000-0000-0000-000000000006")!,
        path: "/builtin/devcheck.sh",
        addedAt: Date(timeIntervalSince1970: 0),
        isBuiltIn: true,
        summary: "一键查看常用开发工具版本与路径（Git/Node/Python/Go/Docker 等）",
        keywords: ["devcheck", "dev", "env", "version", "版本", "环境", "工具链"],
        builtInSource: ###"""
        #!/bin/bash
        set -u

        C_RESET=$'\033[0m'
        C_BOLD=$'\033[1m'
        C_DIM=$'\033[2m'
        C_GREEN=$'\033[32m'
        C_CYAN=$'\033[36m'
        C_BLUE=$'\033[34m'

        echo "${C_BOLD}${C_CYAN}━━━ 开发环境版本速查 ━━━${C_RESET}"

        INSTALLED=0

        check_tool() {
            local name="$1"
            local bin="$2"
            shift 2
            local path
            path=$(command -v "$bin" 2>/dev/null || true)
            if [ -z "$path" ]; then
                printf "  ${C_DIM}– %-12s 未安装${C_RESET}\n" "$name"
                return 0
            fi
            INSTALLED=$((INSTALLED + 1))
            local ver
            ver=$("$@" 2>&1 | head -n 1 | tr -d '\r')
            printf "  ${C_GREEN}✓${C_RESET} ${C_BOLD}%-12s${C_RESET} ${C_BLUE}%-30s${C_RESET} ${C_DIM}%s${C_RESET}\n" \
                "$name" "${ver:0:29}" "$path"
        }

        check_tool "Git"      git        git --version
        check_tool "Homebrew" brew       brew --version
        check_tool "Xcode"    xcodebuild xcodebuild -version
        check_tool "Swift"    swift      swift --version
        check_tool "Node.js"  node       node -v
        check_tool "npm"      npm        npm -v
        check_tool "pnpm"     pnpm       pnpm -v
        check_tool "Bun"      bun        bun --version
        check_tool "Python"   python3    python3 --version
        check_tool "Go"       go         go version
        check_tool "Rust"     rustc      rustc --version
        check_tool "Java"     java       java -version
        check_tool "Docker"   docker     docker --version
        check_tool "kubectl"  kubectl    kubectl version --client

        echo ""
        echo "${C_GREEN}✓ 已检测到 ${INSTALLED} 项已安装的开发工具${C_RESET}"
        """###
    )

    private static let portScript = LocalScript(
        id: UUID(uuidString: "B1000000-0000-0000-0000-000000000007")!,
        path: "/builtin/port.sh",
        addedAt: Date(timeIntervalSince1970: 0),
        isBuiltIn: true,
        summary: "查看指定端口占用的进程与 PID（支持一键复制进程号），用法: port 3000",
        keywords: ["port", "lsof", "pid", "listen", "端口", "进程", "占用", "端口号"],
        builtInSource: ###"""
        #!/bin/bash
        set -u

        C_RESET=$'\033[0m'
        C_BOLD=$'\033[1m'
        C_DIM=$'\033[2m'
        C_RED=$'\033[31m'
        C_GREEN=$'\033[32m'
        C_YELLOW=$'\033[33m'
        C_BLUE=$'\033[34m'
        C_CYAN=$'\033[36m'

        RAW_PORT="${1:-}"
        PORT="${RAW_PORT#:}"

        if [ -z "$PORT" ]; then
            echo "${C_YELLOW}用法: port <端口号>${C_RESET}"
            echo "  ${C_DIM}示例: scripts port 3000  或  scripts port :8080${C_RESET}"
            exit 1
        fi

        if ! [[ "$PORT" =~ ^[0-9]+$ ]] || [ "$PORT" -lt 1 ] || [ "$PORT" -gt 65535 ]; then
            echo "${C_RED}✗ 无效的端口号: ${RAW_PORT}（请输入 1-65535 之间的数字）${C_RESET}"
            exit 1
        fi

        echo "${C_BOLD}${C_CYAN}━━━ 端口 :${PORT} 占用进程 ━━━${C_RESET}"

        ROWS=$(lsof -nP -i ":${PORT}" 2>/dev/null | awk 'NR>1 {
            cmd=$1; pid=$2; user=$3; proto=$8;
            name="";
            for (i=9; i<=NF; i++) {
                name = (name == "" ? $i : name " " $i);
            }
            key = pid "|" cmd "|" user "|" proto "|" name;
            if (!seen[key]++) print pid "\t" cmd "\t" user "\t" proto "\t" name;
        }' | sort -n -k1,1)

        if [ -z "$ROWS" ]; then
            echo "  ${C_DIM}当前没有检测到占用端口 :${PORT} 的进程${C_RESET}"
            echo "  ${C_DIM}（若为其他用户或 root 启动的服务，可能需要更高权限查看）${C_RESET}"
            exit 0
        fi

        printf "  ${C_DIM}%-8s %-18s %-10s %-6s %s${C_RESET}\n" "PID" "PROCESS" "USER" "PROTO" "ENDPOINT"
        echo "  ${C_DIM}──────────────────────────────────────────────────────────────${C_RESET}"

        PIDS=""
        PID_COUNT=0
        ROW_COUNT=0
        while IFS=$'\t' read -r pid cmd user proto name; do
            [ -z "$pid" ] && continue
            ROW_COUNT=$((ROW_COUNT + 1))
            printf "  ${C_BOLD}${C_BLUE}%-8s${C_RESET} ${C_GREEN}%-18s${C_RESET} ${C_DIM}%-10s %-6s${C_RESET} %s\n" \
                "$pid" "${cmd:0:17}" "${user:0:9}" "$proto" "$name"
            case ",${PIDS}," in
                *",${pid},"*) ;;
                *)
                    PIDS="${PIDS:+${PIDS},}${pid}"
                    PID_COUNT=$((PID_COUNT + 1))
                    ;;
            esac
        done <<< "$ROWS"

        echo ""
        echo "${C_BOLD}${C_CYAN}━━━ 进程详情 ━━━${C_RESET}"
        IFS=',' read -ra PID_ARR <<< "$PIDS"
        for pid in "${PID_ARR[@]}"; do
            cmd_line=$(ps -p "$pid" -o args= 2>/dev/null | sed 's/^[[:space:]]*//')
            [ -z "$cmd_line" ] && cmd_line="(无法读取命令行)"
            printf "  ${C_BOLD}${C_BLUE}PID %-7s${C_RESET} ${C_DIM}%s${C_RESET}\n" "$pid" "$cmd_line"
        done

        echo ""
        echo "${C_GREEN}✓ 共发现 ${PID_COUNT} 个进程（${ROW_COUNT} 条连接）占用端口 :${PORT}  [PID: ${PIDS}]${C_RESET}"
        """###
    )

    private static let killScript = LocalScript(
        id: UUID(uuidString: "B1000000-0000-0000-0000-000000000008")!,
        path: "/builtin/kill.sh",
        addedAt: Date(timeIntervalSince1970: 0),
        isBuiltIn: true,
        summary: "按 PID 结束进程（支持多个 PID，加 -9 或 -f 强制结束），用法: kill 12345",
        keywords: ["kill", "stop", "terminate", "pid", "结束", "杀掉", "进程", "关闭"],
        builtInSource: ###"""
        #!/bin/bash
        set -u

        C_RESET=$'\033[0m'
        C_BOLD=$'\033[1m'
        C_DIM=$'\033[2m'
        C_RED=$'\033[31m'
        C_GREEN=$'\033[32m'
        C_YELLOW=$'\033[33m'
        C_BLUE=$'\033[34m'
        C_CYAN=$'\033[36m'

        FORCE=0
        PIDS=()

        for arg in "$@"; do
            case "$arg" in
                -9|-f|--force|-KILL|KILL|SIGKILL)
                    FORCE=1
                    ;;
                -h|--help)
                    echo "${C_YELLOW}用法: kill [-9|-f] <PID> [PID2 ...]${C_RESET}"
                    echo "  ${C_DIM}示例: scripts kill 12345  或  scripts kill -9 12345${C_RESET}"
                    exit 0
                    ;;
                *)
                    IFS=',' read -ra PARTS <<< "$arg"
                    for part in "${PARTS[@]}"; do
                        [ -n "$part" ] && PIDS+=("$part")
                    done
                    ;;
            esac
        done

        if [ "${#PIDS[@]}" -eq 0 ]; then
            echo "${C_YELLOW}用法: kill [-9|-f] <PID> [PID2 ...]${C_RESET}"
            echo "  ${C_DIM}示例: scripts kill 12345  或  scripts kill -9 12345${C_RESET}"
            echo "  ${C_DIM}提示: 默认发送 SIGTERM 温和结束，附加 -9 或 -f 可强制结束${C_RESET}"
            exit 1
        fi

        SIGNAL="TERM"
        SIGNAL_LABEL="SIGTERM"
        if [ "$FORCE" -eq 1 ]; then
            SIGNAL="KILL"
            SIGNAL_LABEL="SIGKILL (-9)"
        fi

        echo "${C_BOLD}${C_CYAN}━━━ 结束进程 (${SIGNAL_LABEL}) ━━━${C_RESET}"

        FAILED=0
        KILLED=0

        for pid in "${PIDS[@]}"; do
            if ! [[ "$pid" =~ ^[0-9]+$ ]] || [ "$pid" -le 1 ]; then
                echo "  ${C_RED}✗ 无效或受保护的 PID: ${pid}${C_RESET}"
                FAILED=$((FAILED + 1))
                continue
            fi

            if ! kill -0 "$pid" 2>/dev/null; then
                if ps -p "$pid" >/dev/null 2>&1; then
                    echo "  ${C_RED}✗ PID ${pid} 无权限操作（可能需要更高权限）${C_RESET}"
                else
                    echo "  ${C_YELLOW}⚠ 未找到 PID ${pid} 对应的进程（可能已退出）${C_RESET}"
                fi
                FAILED=$((FAILED + 1))
                continue
            fi

            proc_name=$(ps -p "$pid" -o comm= 2>/dev/null | xargs basename 2>/dev/null || echo "unknown")
            proc_args=$(ps -p "$pid" -o args= 2>/dev/null | sed 's/^[[:space:]]*//')
            printf "  ${C_BLUE}PID %-7s${C_RESET} ${C_BOLD}%s${C_RESET} ${C_DIM}%s${C_RESET}\n" "$pid" "$proc_name" "${proc_args:0:72}"

            if ! kill -s "$SIGNAL" "$pid" 2>/dev/null; then
                echo "  ${C_RED}✗ 发送 ${SIGNAL_LABEL} 到 PID ${pid} 失败${C_RESET}"
                FAILED=$((FAILED + 1))
                continue
            fi

            exited=0
            for _ in 1 2 3 4 5 6; do
                if ! kill -0 "$pid" 2>/dev/null; then
                    exited=1
                    break
                fi
                sleep 0.1
            done

            if [ "$exited" -eq 1 ]; then
                echo "  ${C_GREEN}✓ 已结束进程 ${pid} (${proc_name})${C_RESET}"
                KILLED=$((KILLED + 1))
            else
                echo "  ${C_YELLOW}⚠ 已向 PID ${pid} 发送 ${SIGNAL_LABEL}，但进程仍在运行${C_RESET}"
                if [ "$FORCE" -eq 0 ]; then
                    echo "  ${C_DIM}  可使用: scripts kill -9 ${pid} 强制结束${C_RESET}"
                fi
                FAILED=$((FAILED + 1))
            fi
        done

        echo ""
        if [ "$FAILED" -eq 0 ]; then
            echo "${C_GREEN}✓ 完成：共结束 ${KILLED} 个进程${C_RESET}"
            exit 0
        else
            echo "${C_YELLOW}完成：成功 ${KILLED} 个，未结束/失败 ${FAILED} 个${C_RESET}"
            [ "$KILLED" -gt 0 ] && exit 0 || exit 1
        fi
        """###
    )
}
