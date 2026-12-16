#!/bin/bash
# 修复版本 podgg 脚本
# 修复点清单（本版）：
# 1-27. （同前版，略）
# 28.【修复】select_or_add_private_repo 识别「新增」选项(repo_count+1)，静默进入新增分支
# 29.【修复】pod repo push 重试循环最后一次失败后不再空等 sleep
# 30.【修复】pod lib create 移除非法参数；正常模式改为【用户交互】不再替用户拍板；
#           仅 --test 测试模式才喂 printf 应答序列
# 31.【修复】颜色初始化先探测 tput 存在再取色
# 32.【修复】pod repo push 失败分类：收窄 lint 不可重试签名，反向识别可重试网络/同步错误
# 33.【知悉不改】s.author/s.source 多行 sed 静默无操作，由后续 lint 暴露
# 34.【知悉不改】grep|sed|head 管道 SIGPIPE 141，当前无害
# 35.【修复】create_pod_lib 第二次 git commit 前判是否有改动
# 36.【修复】select_or_add_private_repo 的 read 变量补 local
# 37.【本版修复】恢复 create 段的 timeout 600 保护（仅包 pod lib create，防模板 clone 卡死）
# 38.【本版修复】create 正常路径不再喂应答序列，交还用户交互；应答序列仅测试模式使用
# 39.【知悉】测试模式的应答序列依赖 CocoaPods 版本模板提问顺序，需与实际版本对齐后固化

set -uo pipefail

if [ -t 1 ] && command -v tput >/dev/null 2>&1; then
    RED=$(tput setaf 1 2>/dev/null || true)
    GREEN=$(tput setaf 2 2>/dev/null || true)
    YELLOW=$(tput setaf 3 2>/dev/null || true)
    BLUE=$(tput setaf 4 2>/dev/null || true)
    NC=$(tput sgr0 2>/dev/null || true)
else
    RED=""; GREEN=""; YELLOW=""; BLUE=""; NC=""
fi

MAX_RETRIES=3
RETRY_DELAY=5
POD_REPO_RETRIES=5
TEST_MODE=0
DEFAULT_VERSION="0.1.0"
DEFAULT_BRANCH="master"
TEST_POD_NAME="GGTestPods"
TEST_SOURCE_URL="git@gitee.com:6022463/GGTestPods.git"

command_exists() { command -v "$1" >/dev/null 2>&1; }

validate_and_clean_version() {
    local raw_version="$1" cleaned_version
    cleaned_version=$(printf '%s' "$raw_version" | cut -d'#' -f1 | sed -E 's/^[[:space:]]+|[[:space:]]+$//g')
    if ! [[ "$cleaned_version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
        printf "%b错误：版本号格式无效 - %s%b\n" "$RED" "$cleaned_version" "$NC" >&2
        printf "%b版本号必须符合语义化规范（x.y.z）%b\n" "$YELLOW" "$NC" >&2
        return 1
    fi
    echo "$cleaned_version"; return 0
}

get_git_root() {
    local root
    root=$(git rev-parse --show-toplevel 2>/dev/null)
    if [ -n "$root" ] && [ -d "$root/.git" ]; then echo "$root"; return 0; fi
    return 1
}

ensure_in_git_repo() {
    local command_name="$1"
    if ! get_git_root >/dev/null; then
        printf "%b错误：执行 %s 命令需要在 Git 仓库中%b\n" "$RED" "$command_name" "$NC" >&2
        printf "%b请先进入一个 Git 仓库目录，或使用 create 命令创建新仓库%b\n" "$YELLOW" "$NC" >&2
        exit 1
    fi
}

retry_command() {
    local cmd="$1" description="$2" retries=${3:-$MAX_RETRIES}
    local total=$retries rc=0 attempt=0
    while [ "$retries" -gt 0 ]; do
        attempt=$((total - retries + 1))
        printf "%b%s...（第 %d/%d 次尝试）%b\n" "$BLUE" "$description" "$attempt" "$total" "$NC" >&2
        eval "$cmd"; rc=$?
        if [ "$rc" -eq 0 ]; then
            printf "%b%s成功%b\n" "$GREEN" "$description" "$NC" >&2; return 0
        fi
        retries=$((retries - 1))
        printf "%b%s失败（错误码: %d）%b\n" "$YELLOW" "$description" "$rc" "$NC" >&2
        if [ "$retries" -gt 0 ]; then
            printf "%b将在 %d 秒后重试（剩余 %d 次）%b\n" "$YELLOW" "$RETRY_DELAY" "$retries" "$NC" >&2
            sleep "$RETRY_DELAY"
        fi
    done
    printf "%b%s失败，已达到最大重试次数%b\n" "$RED" "$description" "$NC" >&2
    return "$rc"
}

list_private_spec_repos() {
    pod repo list 2>/dev/null | awk '
        /^[^[:space:]-]/ { repo=$0; gsub(/^[[:space:]]+|[[:space:]]+$/, "", repo); url=""; next }
        /^[[:space:]]*-[[:space:]]*URL:/ {
            line=$0; sub(/^[[:space:]]*-[[:space:]]*URL:[[:space:]]*/, "", line)
            gsub(/^[[:space:]]+|[[:space:]]+$/, "", line); url=line
            if (repo != "" && repo != "trunk" && url != "") print repo "|" url
        }
    ' | grep -v '^trunk|' | grep .
}

select_or_add_private_repo() {
    printf "\n%b===== 选择私有 Spec 仓库 =====%b\n" "$BLUE" "$NC" >&2
    local repo_list; repo_list=$(list_private_spec_repos)
    local -a repo_arr=()
    local name url
    while IFS='|' read -r name url; do
        if [ -n "$name" ] && [ -n "$url" ]; then repo_arr+=("$name|$url"); fi
    done <<< "$repo_list"
    local repo_count=${#repo_arr[@]}

    if [ "$repo_count" -eq 0 ]; then
        printf "%b本地暂无任何私有 Spec 仓库，请新增%b\n" "$YELLOW" "$NC" >&2
    else
        local idx=1 item
        for item in "${repo_arr[@]}"; do
            IFS='|' read -r name url <<< "$item"
            printf "%b[%d] %-25s -> %s%b\n" "$GREEN" "$idx" "$name" "$url" "$NC" >&2
            idx=$((idx+1))
        done
        printf "%b[%d] 新增一个私有 Spec 仓库%b\n" "$YELLOW" "$idx" "$NC" >&2

        local sel_idx
        read -r -p "请输入编号选择仓库: " sel_idx
        if [[ "$sel_idx" =~ ^[0-9]+$ ]]; then
            if [ "$sel_idx" -ge 1 ] && [ "$sel_idx" -le "$repo_count" ]; then
                local sel_name
                IFS='|' read -r sel_name _ <<< "${repo_arr[$((sel_idx-1))]}"
                echo "$sel_name"; return 0
            elif [ "$sel_idx" -eq $((repo_count + 1)) ]; then
                :
            else
                printf "%b输入无效，进入新增流程%b\n" "$YELLOW" "$NC" >&2
            fi
        else
            printf "%b输入无效，进入新增流程%b\n" "$YELLOW" "$NC" >&2
        fi
    fi

    printf "%b开始添加新私有 Spec 仓库%b\n" "$BLUE" "$NC" >&2
    local new_repo_name new_repo_url
    read -r -p "Spec 仓库名称: " new_repo_name
    read -r -p "Spec 仓库 Git 地址(git@ / https): " new_repo_url
    if [ -z "$new_repo_name" ] || [ -z "$new_repo_url" ]; then
        printf "%b仓库名称和地址不能为空%b\n" "$RED" "$NC" >&2; exit 1
    fi
    if ! retry_command "pod repo add \"$new_repo_name\" \"$new_repo_url\"" "添加私有 Spec 仓库" "$POD_REPO_RETRIES" >&2; then
        printf "%b添加私有 Spec 仓库失败%b\n" "$RED" "$NC" >&2; exit 1
    fi
    retry_command "pod repo update \"$new_repo_name\"" "同步新 spec 仓库" "$POD_REPO_RETRIES" >&2
    echo "$new_repo_name"; return 0
}

check_dependencies() {
    local dependencies=("pod" "git" "tput" "sed" "awk") dep
    for dep in "${dependencies[@]}"; do
        if ! command_exists "$dep"; then
            printf "%b错误：未安装 %s，请先安装后再运行脚本%b\n" "$RED" "$dep" "$NC" >&2
            exit 1
        fi
    done
}

read_with_test() {
    local prompt="$1" var_name="$2" default_value="$3" test_value="$4" input
    if [ "$TEST_MODE" -eq 1 ]; then
        printf "%b测试模式: %s -> 使用预设值: %s%b\n" "$YELLOW" "$prompt" "$test_value" "$NC" >&2
        printf -v "$var_name" '%s' "$test_value"; return
    fi
    if [ -n "$default_value" ]; then
        read -r -p "$prompt [默认: $default_value]: " input
        input=${input:-$default_value}
    else
        read -r -p "$prompt: " input
    fi
    printf -v "$var_name" '%s' "$input"
}

configure_git_remote() {
    local git_url="$1" branch_name="$2" target_dir="$3" pod_name="$4"
    printf "\n%b【Git 仓库配置】%b\n" "$BLUE" "$NC" >&2
    printf "%b开始自动配置 Git 远程仓库...%b\n" "$BLUE" "$NC" >&2
    cd "$target_dir" || { printf "%b无法进入目录 %s%b\n" "$RED" "$target_dir" "$NC" >&2; return 1; }

    if ! git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
        git init || { printf "%bGit 仓库初始化失败%b\n" "$RED" "$NC" >&2; return 1; }
    fi

    local existing_remote
    existing_remote=$(git remote get-url origin 2>/dev/null || true)
    if [ -n "$existing_remote" ]; then
        if [ "$existing_remote" != "$git_url" ]; then
            printf "%b更新远程仓库为: %s%b\n" "$YELLOW" "$git_url" "$NC" >&2
            git remote set-url origin "$git_url"
        fi
    else
        git remote add origin "$git_url" || { printf "%b添加远程仓库失败%b\n" "$RED" "$NC" >&2; return 1; }
    fi

    if ! git show-ref --verify --quiet "refs/heads/$branch_name"; then
        git checkout -b "$branch_name"
    else
        git checkout "$branch_name"
    fi

    if git ls-remote --exit-code origin "$branch_name" >/dev/null 2>&1; then
        printf "%b拉取远程分支内容...%b\n" "$YELLOW" "$NC" >&2
        if ! git pull --no-rebase --allow-unrelated-histories --strategy-option ours origin "$branch_name"; then
            printf "%b拉取失败，尝试以本地为准强制合并%b\n" "$YELLOW" "$NC" >&2
            git merge --abort 2>/dev/null || true
            git reset --hard HEAD
            printf "%b已回退到本地 HEAD，请手动检查与远端的差异%b\n" "$YELLOW" "$NC" >&2
        fi
    fi

    git add .
    if ! git diff --cached --quiet; then git commit -m "Initial commit for $pod_name"; fi

    if ! git push -u origin "$branch_name"; then
        printf "%b推送代码失败，请手动执行: git push -u origin %s%b\n" "$YELLOW" "$branch_name" "$NC" >&2
    else
        printf "%bGit 远程仓库配置完成%b\n" "$GREEN" "$NC" >&2
    fi
}

find_main_podspec() {
    local git_root="$1" dir_name main_spec found_spec
    dir_name=$(basename "$git_root"); main_spec="${dir_name}.podspec"
    found_spec=$(find "$git_root" -name "$main_spec" 2>/dev/null | head -n 1)
    if [ -z "$found_spec" ] || [ ! -f "$found_spec" ]; then
        found_spec=$(find "$git_root" -name "*.podspec" 2>/dev/null | head -n 1)
    fi
    echo "$found_spec"
}

create_pod_lib() {
    local current_dir; current_dir=$(pwd)
    printf "%b===== 创建 Pod 库 =====%b\n" "$BLUE" "$NC"
    printf "%b极简模式：仅需要输入必要信息%b\n" "$YELLOW" "$NC"

    read_with_test "请输入 Pod 名称" "pod_name" "" "$TEST_POD_NAME"
    read_with_test "请输入源代码仓库地址" "source_url" "" "$TEST_SOURCE_URL"

    if [ -z "$pod_name" ]; then
        printf "%bPod 名称不能为空%b\n" "$RED" "$NC" >&2; exit 1
    fi
    if [ -z "$source_url" ]; then
        printf "%b源代码仓库地址不能为空%b\n" "$RED" "$NC" >&2; exit 1
    fi
    if ! [[ "$pod_name" =~ ^[A-Za-z0-9_]+$ ]]; then
        printf "%b错误：Pod 名称只能包含字母、数字和下划线%b\n" "$RED" "$NC" >&2; exit 1
    fi

    local target_dir="$current_dir/$pod_name"
    if [ -d "$target_dir" ] || [ -f "$target_dir" ]; then
        local continue_confirm
        read -r -p "$(printf "%b目录已存在，是否继续？(y/n): %b" "$YELLOW" "$NC")" continue_confirm
        if [ "$continue_confirm" != "y" ] && [ "$continue_confirm" != "Y" ]; then
            printf "%b操作已取消%b\n" "$YELLOW" "$NC"; exit 0
        fi
        printf "%b清理已存在的目录: %s%b\n" "$YELLOW" "$target_dir" "$NC" >&2
        rm -rf "$target_dir"
    fi

    read_with_test "请输入初始版本号" "pod_version_input" "$DEFAULT_VERSION" "$DEFAULT_VERSION"
    local pod_version
    pod_version=$(validate_and_clean_version "$pod_version_input") || exit 1

    local branch_name=$DEFAULT_BRANCH homepage=$source_url
    local pod_summary="A reusable pod library"
    local pod_description="A reusable pod library for iOS/macOS development"
    local author_name="Developer" author_email="developer@example.com"

    printf "\n%b【创建 Pod 库结构】%b\n" "$BLUE" "$NC"

    # 【修复 37】恢复 timeout 保护：仅包 pod lib create（含网络 clone 模板），防卡死
    # 【修复 38】正常路径交还用户交互，不再喂应答序列；仅 TEST_MODE 才喂
    local create_retries=$MAX_RETRIES
    local success=0
    while [ "$create_retries" -gt 0 ]; do
        printf "%b创建 Pod 项目（剩余尝试次数: %d）...%b\n" "$BLUE" "$create_retries" "$NC"
        local create_rc=1

        if [ "$TEST_MODE" -eq 1 ]; then
            # 【修复 39】测试模式专用：无人值守喂应答，需与所用 CocoaPods 版本对齐
            printf "%b测试模式：自动喂入应答序列（跨版本可能脆弱）%b\n" "$YELLOW" "$NC" >&2
            if command_exists timeout; then
                if printf 'iOS\nSwift\nYes\nNone\nNo\nGP\n' | \
                    timeout 600 pod lib create "$pod_name" \
                    --template-url=https://github.com/CocoaPods/pod-template.git; then
                    create_rc=0
                fi
            else
                if printf 'iOS\nSwift\nYes\nNone\nNo\nGP\n' | \
                    pod lib create "$pod_name" \
                    --template-url=https://github.com/CocoaPods/pod-template.git; then
                    create_rc=0
                fi
            fi
        else
            # 【修复 38】正常路径：交还用户交互，pod lib create 自己问、用户自己答
            if command_exists timeout; then
                if timeout 600 pod lib create "$pod_name" \
                    --template-url=https://github.com/CocoaPods/pod-template.git; then
                    create_rc=0
                fi
            else
                if pod lib create "$pod_name" \
                    --template-url=https://github.com/CocoaPods/pod-template.git; then
                    create_rc=0
                fi
            fi
        fi

        if [ "$create_rc" -eq 0 ]; then success=1; break; fi
        create_retries=$((create_retries - 1))
        if [ "$create_retries" -gt 0 ]; then
            printf "%b失败，%d 秒后重试%b\n" "$YELLOW" "$RETRY_DELAY" "$NC"
            sleep "$RETRY_DELAY"
        fi
    done

    if [ "$success" -eq 0 ]; then
        printf "%b创建 pod 库结构失败%b\n" "$RED" "$NC" >&2; exit 1
    fi
    if [ ! -d "$target_dir" ]; then
        printf "%b错误：Pod 创建目录不存在%b\n" "$RED" "$NC" >&2; exit 1
    fi
    cd "$target_dir" || exit 1

    configure_git_remote "$source_url" "$branch_name" "$target_dir" "$pod_name"

    local found_spec
    found_spec=$(find_main_podspec "$target_dir")
    if [ -z "$found_spec" ] || [ ! -f "$found_spec" ]; then
        printf "%b错误：未找到 podspec 文件%b\n" "$RED" "$NC" >&2; exit 1
    fi
    printf "%b找到 podspec 文件: %s%b\n" "$GREEN" "$found_spec" "$NC"

    cp "$found_spec" "${found_spec}.backup"

    sed -i.bak -E "s#(s\.name[[:space:]]*=[[:space:]]*['\"]).*(['\"])#\1$pod_name\2#" "$found_spec"
    sed -i.bak -E "s#(s\.version[[:space:]]*=[[:space:]]*['\"]).*(['\"])#\1$pod_version\2#" "$found_spec"
    sed -i.bak -E "s#(s\.summary[[:space:]]*=[[:space:]]*['\"]).*(['\"])#\1$pod_summary\2#" "$found_spec"
    sed -i.bak -E "s#(s\.homepage[[:space:]]*=[[:space:]]*['\"]).*(['\"])#\1$homepage\2#" "$found_spec"
    sed -i.bak -E "s#(s\.author[[:space:]]*{[[:space:]]*['\"]).*(['\"][[:space:]]*=>[[:space:]]*['\"]).*(['\"][[:space:]]*})#\1$author_name\2$author_email\3#" "$found_spec"
    sed -i.bak -E "s#(s\.source[[:space:]]*=[[:space:]]*{[[:space:]]*:git[[:space:]]*=>[[:space:]]*['\"]).*(['\"])#\1$source_url\2#" "$found_spec"

    rm -f "${found_spec}.bak"

    git add "$found_spec"
    if ! git diff --cached --quiet; then
        git commit -m "Update podspec with version $pod_version"
    fi

    printf "\n%b===== 创建完成 =====%b\n" "$GREEN" "$NC"
    printf "%bPod 库已创建在: %s%b\n" "$GREEN" "$target_dir" "$NC"
    printf "%b自动进入项目目录...%b\n" "$BLUE" "$NC"
    cd "$target_dir" || {
        printf "%b无法进入项目目录，可手动执行: cd %s%b\n" "$YELLOW" "$target_dir" "$NC" >&2
        return 1
    }
}

push_with_pull() {
    local remote="${1:-origin}" branch="${2:-}"
    if [ -z "$branch" ]; then
        printf "%b错误：未指定分支名%b\n" "$RED" "$NC" >&2; return 1
    fi
    git checkout "$branch" || {
        printf "%b切换到当前分支 %s 失败%b\n" "$RED" "$branch" "$NC" >&2; return 1
    }

    local commit_count=0
    if git rev-parse --verify HEAD >/dev/null 2>&1; then
        commit_count=$(git rev-list --count HEAD 2>/dev/null || echo 0)
    fi
    local is_new_repo=0
    if [ "$commit_count" -lt 2 ]; then is_new_repo=1; fi

    if [ "$is_new_repo" -eq 1 ]; then
        printf "%b检测到新仓库（提交记录少），直接推送避免冲突%b\n" "$YELLOW" "$NC"
        if ! git push -u "$remote" "$branch"; then
            printf "%b新仓库推送失败，尝试强制推送（--force-with-lease）%b\n" "$YELLOW" "$NC"
            if ! git push -u "$remote" "$branch" --force-with-lease; then
                printf "%b推送失败，对于新仓库，您可以手动执行：%b\n" "$RED" "$NC"
                printf "%bgit push -u %s %s%b\n" "$BLUE" "$remote" "$branch" "$NC"
                return 1
            fi
        fi
        return 0
    else
        if ! git pull --rebase "$remote" "$branch"; then
            printf "%b拉取失败，可能存在冲突%b\n" "$RED" "$NC"
            printf "%b请解决冲突后执行: git rebase --continue，然后手动推送%b\n" "$YELLOW" "$NC"
            return 1
        fi
        if ! git push "$remote" "$branch"; then
            printf "%b推送失败，请手动执行: git push %s %s%b\n" "$RED" "$remote" "$branch" "$NC"
            return 1
        fi
        return 0
    fi
}

# 交互式收集额外的 spec 源；返回逗号分隔的源列表（不含官方源），空表示不追加
collect_extra_sources() {
    local -a extra=()
    printf "\n%b===== 配置依赖解析源（可选）=====%b\n" "$BLUE" "$NC" >&2
    printf "%b如果本 Pod 依赖了私有源中的库，请填写这些私有 Spec 仓库地址（或已注册的源名）。%b\n" "$YELLOW" "$NC" >&2
    printf "%b多个源用逗号分隔；直接回车表示不额外配置。%b\n" "$YELLOW" "$NC" >&2
    printf "%b示例: git@gitee.com:xxx/MySpecs.git 或 my_private_repo%b\n" "$BLUE" "$NC" >&2

    local input
    read -r -p "额外 Spec 源（可留空）: " input
    input=$(printf '%s' "$input" | sed -E 's/^[[:space:]]+|[[:space:]]+$//g')
    if [ -z "$input" ]; then
        return 0
    fi

    # 清理逗号间空白，丢弃空项
    local item
    IFS=',' read -ra parts <<< "$input"
    for item in "${parts[@]}"; do
        item=$(printf '%s' "$item" | sed -E 's/^[[:space:]]+|[[:space:]]+$//g')
        [ -n "$item" ] && extra+=("$item")
    done

    if [ "${#extra[@]}" -eq 0 ]; then
        return 0
    fi

    local IFS=','
    printf '%s' "${extra[*]}"
}

upload_pod() {
    ensure_in_git_repo "upload"
    local git_root; git_root=$(get_git_root)
    printf "%b===== 上传 Pod（私有 Spec 仓库模式） =====%b\n" "$BLUE" "$NC"
    printf "%b【重要】本脚本已不再支持 CocoaPods Trunk 官方公有源上传%b\n" "$YELLOW" "$NC"

    local podspec_file
    podspec_file=$(find_main_podspec "$git_root")
    if [ -z "$podspec_file" ] || [ ! -f "$podspec_file" ]; then
        printf "%b错误：未找到 podspec 文件%b\n" "$RED" "$NC" >&2; exit 1
    fi

    local pod_name version
    pod_name=$(grep -E 's\.name[[:space:]]*=[[:space:]]*["'\''].*["'\'']' "$podspec_file" | sed -E 's/.*s\.name[[:space:]]*=[[:space:]]*["'\''](.*)["'\''].*/\1/' | head -n 1)
    version=$(grep -E 's\.version[[:space:]]*=[[:space:]]*["'\''].*["'\'']' "$podspec_file" | sed -E 's/.*s\.version[[:space:]]*=[[:space:]]*["'\''](.*)["'\''].*/\1/' | head -n 1)

    if [ -z "$pod_name" ] || [ -z "$version" ]; then
        printf "%b错误：无法从 podspec 提取必要信息（name/version）%b\n" "$RED" "$NC" >&2; exit 1
    fi
    version=$(validate_and_clean_version "$version") || exit 1

    local current_branch
    current_branch=$(git rev-parse --abbrev-ref HEAD)
    printf "%b当前工作分支: %s%b\n" "$BLUE" "$current_branch" "$NC"

    local commit_count=0
    if git rev-parse --verify HEAD >/dev/null 2>&1; then
        commit_count=$(git rev-list --count HEAD 2>/dev/null || echo 0)
    fi
    if [ "$commit_count" -lt 2 ]; then
        printf "%b检测到这可能是新仓库（提交记录较少）%b\n" "$YELLOW" "$NC"
        printf "%b新仓库常因远程默认文件（如 README）导致冲突，脚本会自动处理%b\n" "$YELLOW" "$NC"
    fi

    printf "\n%b【代码提交】%b\n" "$BLUE" "$NC"
    printf "1. 自动提交并推送\n"
    printf "2. 手动处理（完成后请按回车）\n"
    local upload_mode
    read -r -p "请选择 [1/2，默认: 1]: " upload_mode
    upload_mode=${upload_mode:-1}
    if ! [[ "$upload_mode" =~ ^[0-9]+$ ]]; then upload_mode=1; fi

    if [ "$upload_mode" -eq 1 ]; then
        git add .
        if ! git diff --cached --quiet; then git commit -m "Update to version $version"; fi
        push_with_pull "origin" "$current_branch" || exit 1
    else
        if [ "$commit_count" -lt 2 ]; then
            printf "%b提示：对于新仓库，推荐使用此命令推送：%b\n" "$BLUE" "$NC"
            printf "%bgit push -u origin %s%b\n" "$GREEN" "$current_branch" "$NC"
        fi
        read -r -p "请确保已完成提交和推送，按回车继续..." _
    fi

    printf "\n%b【创建版本 Tag】%b\n" "$BLUE" "$NC"
    if ! git tag | grep -q "^${version}$"; then
        git tag "$version"
        printf "%b创建 tag: %s%b\n" "$GREEN" "$version" "$NC"
        if ! retry_command "git push origin \"$version\"" "推送版本 tag $version"; then
            printf "%b警告：tag %s 推送失败，请手动执行 git push origin %s%b\n" "$YELLOW" "$version" "$version" "$NC" >&2
        fi
    else
        printf "%b警告：tag %s 已存在，跳过创建 tag%b\n" "$YELLOW" "$version" "$NC"
    fi

    local spec_repo_name
    spec_repo_name=$(select_or_add_private_repo)
    if [ -z "$spec_repo_name" ]; then
        printf "%b错误：未获取到有效的 Spec 仓库名%b\n" "$RED" "$NC" >&2; exit 1
    fi
    printf "%b已选择 Spec 仓库: %s%b\n" "$GREEN" "$spec_repo_name" "$NC"

    # ---------- 交互式收集额外依赖解析源 ----------
    local extra_sources
    extra_sources=$(collect_extra_sources)

    # 组装 --sources 参数（字符串）
    local sources_arg=""
    if [ -n "$extra_sources" ]; then
        sources_arg="--sources=${extra_sources},https://cdn.cocoapods.org/"
        printf "%b将使用以下源解析依赖: %s,https://cdn.cocoapods.org/%b\n" "$GREEN" "$extra_sources" "$NC"
    else
        printf "%b未配置额外源，lint/push 将仅使用默认官方源行为%b\n" "$YELLOW" "$NC"
    fi

    retry_command "pod repo update \"$spec_repo_name\"" "更新私有 Spec 仓库 $spec_repo_name" "$POD_REPO_RETRIES"

    printf "\n%b【验证并推送到私有 Spec 仓库：%s】%b\n" "$BLUE" "$spec_repo_name" "$NC"

    # verbose 交互
    local verbose_arg=""
    if [[ -r /dev/tty ]]; then
        printf "%b是否开启 --verbose 详细日志？(y/N，直接回车默认不开启): %b" "$YELLOW" "$NC" >&2
        local _verbose_ans=""
        if read -r _verbose_ans < /dev/tty; then
            if [[ "$_verbose_ans" =~ ^[Yy]$ ]]; then
                verbose_arg="--verbose"
                printf "%b已开启 verbose%b\n" "$GREEN" "$NC" >&2
            else
                verbose_arg=""
                printf "%b未开启 verbose%b\n" "$YELLOW" "$NC" >&2
            fi
        else
            printf "%b无法读取交互输入，默认不开启 verbose%b\n" "$YELLOW" "$NC" >&2
        fi
    else
        printf "%b非交互环境（/dev/tty 不可用），跳过 verbose 询问%b\n" "$YELLOW" "$NC" >&2
    fi
    # ================================================

    # lint（字符串形式展开，空值安全）
    if ! pod spec lint "$podspec_file" --allow-warnings --private $verbose_arg $sources_arg; then
        printf "%bpodspec 验证失败%b\n" "$RED" "$NC" >&2; exit 1
    fi

    local upload_output=""
    local upload_success=1
    local push_try=0
    while [ "$push_try" -lt "$POD_REPO_RETRIES" ]; do
        push_try=$((push_try + 1))
        # push（字符串形式展开，空值安全）
        upload_output=$(pod repo push "$spec_repo_name" "$podspec_file" \
            --allow-warnings --skip-import-validation $verbose_arg $sources_arg 2>&1)
        upload_success=$?
        if [ "$upload_success" -eq 0 ]; then break; fi

        if printf '%s' "$upload_output" | grep -qiE '(timed? out|timeout|connection (reset|refused)|could not find tag|failed to connect|server error \(5|500 internal|502 bad|503 service|504 gateway|econnreset|econnrefused|socketerror\)'; then
            printf "%b检测到可重试的网络/同步错误，继续重试%b\n" "$YELLOW" "$NC" >&2
        elif printf '%s' "$upload_output" | grep -qE '(did not pass validation|Validation failed|^error:|ERROR \|)'; then
            printf "%b检测到 lint/校验类错误，不再重试%b\n" "$YELLOW" "$NC" >&2
            break
        fi

        if [ "$push_try" -lt "$POD_REPO_RETRIES" ]; then
            printf "%b推送失败（第 %d/%d 次），%d 秒后重试...%b\n" "$YELLOW" "$push_try" "$POD_REPO_RETRIES" "$RETRY_DELAY" "$NC" >&2
            sleep "$RETRY_DELAY"
        fi
    done

    printf "%b\n上传过程输出:\n%s%b\n" "$YELLOW" "$upload_output" "$NC"

    if [ "$upload_success" -eq 0 ]; then
        printf "\n%b===== 推送成功 =====%b\n" "$GREEN" "$NC"
        printf "%bPod %s v%s 已成功推送到私有 Spec 源【%s】%b\n" "$GREEN" "$pod_name" "$version" "$spec_repo_name" "$NC"
    else
        printf "\n%b===== 推送过程出现问题 =====%b\n" "$RED" "$NC"
        printf "%b请检查以上错误信息%b\n" "$YELLOW" "$NC"
        printf "%b手动验证命令: pod spec lint %s --allow-warnings --private %s %s%b\n" "$BLUE" "$podspec_file" "$verbose_arg" "$sources_arg" "$NC"
        printf "%b手动推送命令: pod repo push %s %s --allow-warnings --skip-import-validation %s %s%b\n" "$BLUE" "$spec_repo_name" "$podspec_file" "$verbose_arg" "$sources_arg" "$NC"
        exit 1
    fi
}


show_help() {
    printf "%b用法: %s [选项] [命令]%b\n" "$BLUE" "$0" "$NC"
    printf "%b命令:%b\n" "$BLUE" "$NC"
    echo "  create [--test]   创建 Pod 库（极简模式，默认使用 master 分支）"
    echo "  upload            上传 Pod 到【私有 Spec 仓库】（不支持 trunk 公有源）"
    echo "  install           安装为系统命令 'podgg'"
    echo "  uninstall         卸载系统命令"
    echo "  help              显示帮助信息"
}

uninstall_command() {
    if [ "$(id -u)" -ne 0 ]; then
        printf "%b需要管理员权限，请使用 sudo%b\n" "$RED" "$NC" >&2; exit 1
    fi
    local target_path="/usr/local/bin/podgg"
    if [ ! -f "$target_path" ]; then
        printf "%b命令不存在%b\n" "$YELLOW" "$NC"; exit 0
    fi
    rm -f "$target_path" && printf "%b卸载成功%b\n" "$GREEN" "$NC"
}

install_command() {
    if [ "$(id -u)" -ne 0 ]; then
        printf "%b需要管理员权限，请使用 sudo%b\n" "$RED" "$NC" >&2; exit 1
    fi

    local source_path
    if command_exists realpath; then
        source_path=$(realpath "$0")
    else
        source_path="$PWD/$(basename "$0")"
    fi

    local target_path="/usr/local/bin/podgg"

    # 【修复 40】源路径与目标路径相同时跳过 cp，避免 "are identical (not copied)" 报错
    if [ "$source_path" = "$target_path" ]; then
        printf "%b命令已安装在同一位置，跳过复制%b\n" "$YELLOW" "$NC"
        chmod +x "$target_path" || {
            printf "%b设置可执行权限失败%b\n" "$RED" "$NC" >&2; exit 1
        }
        printf "%b安装成功，可使用 'podgg' 命令%b\n" "$GREEN" "$NC"
        return 0
    fi

    cp "$source_path" "$target_path" || {
        printf "%b复制文件失败%b\n" "$RED" "$NC" >&2; exit 1
    }
    chmod +x "$target_path" || {
        printf "%b设置可执行权限失败%b\n" "$RED" "$NC" >&2; exit 1
    }
    printf "%b安装成功，可使用 'podgg' 命令%b\n" "$GREEN" "$NC"
}

main() {
    check_dependencies
    if [ $# -eq 0 ]; then show_help; exit 0; fi
    case "$1" in
        create)
            if [ "${2:-}" = "--test" ]; then
                TEST_MODE=1
                printf "%b===== 测试模式 =====%b\n" "$YELLOW" "$NC"
            fi
            create_pod_lib
            ;;
        upload) upload_pod ;;
        install) install_command ;;
        uninstall) uninstall_command ;;
        help) show_help ;;
        *)
            printf "%b未知命令: %s%b\n" "$RED" "$1" "$NC" >&2
            show_help; exit 1
            ;;
    esac
}

main "$@"