# ai-toolkit：install.sh 选项的 zsh 补全。由 ~/.zshrc 加载，不能单独运行；前置条件：compinit 已加载。
# 用 bash install.sh --setup-completion 开启，会复制到 ~/.local/share/ai-toolkit/completion.zsh，所以不能依赖工程目录的位置。
# 选项增减时要和 install.sh 的 usage、参数检查一起改，tests/test_completion.sh 会核对两边是否一致。

_ai_toolkit_items() { _values -s , '项目' clash agent-net-guard multi-claude multi-codex }

# 已有的账号名。工具没装或出错时没有提示，不在命令行上显示错误
_ai_toolkit_accounts() {
  local -a names
  case $1 in
    claude) names=(${(f)"$(multi-claude list --names 2>/dev/null </dev/null)"}) ;;
    codex) names=(${(f)"$(multi-codex completion --list-accounts 2>/dev/null </dev/null)"}) ;;
  esac
  if (( $#names )); then _values -s , '账号' $names; else _message '账号名，多个用逗号分隔'; fi
}

_ai_toolkit_platforms() {
  local -a names; names=($_ai_toolkit_root/platforms/*.sh(N:t:r))
  (( $#names )) && compadd -- $names
}

_ai_toolkit_install() {
  # 只去掉反斜杠、替换开头的 ~/。不要用 ${(e)...} 展开：那会在按 Tab 时执行命令行里的 $(...)
  local script=${(Q)words[1]} line2=''
  [[ $script == '~/'* ]] && script=$HOME/${script#'~/'}
  # 叫 install.sh 的脚本很多，第 2 行是本工程的说明才继续，否则和没有登记时一样处理
  [[ -f $script && -r $script ]] && { read -r; read -r line2 } < $script 2>/dev/null
  if [[ $line2 != '# ai-toolkit'* ]]; then _default; return; fi

  local _ai_toolkit_root=${script:h}
  local install='--check --force-import --only --clash-url --clash-config --claude --codex --lang'
  local alone='--update-package --setup-completion --killswitch'   # 这三个只能单独用
  _arguments \
    "($alone)--only[只处理列出的项，逗号分隔]:项目:_ai_toolkit_items" \
    "($alone)--clash-url[从指定的 https 地址下载 Clash]:地址: " \
    "($alone)--clash-config[导出的 Clash 配置目录]:目录:_files -/" \
    "($alone)--force-import[用导出的配置覆盖现有配置（先备份）]" \
    "($install --setup-completion --killswitch)--update-package[只更新 packages/ 里的 Clash 离线包]" \
    "($install --update-package --killswitch)--setup-completion[只开启本脚本的 Tab 补全]" \
    "($install --update-package --setup-completion)--killswitch[只处理整机断网开关，逐项询问]" \
    "($alone)--claude[要建的 Claude 账号，逗号分隔]:账号: _ai_toolkit_accounts claude" \
    "($alone)--codex[要建的 Codex 账号，逗号分隔]:账号: _ai_toolkit_accounts codex" \
    "($alone)--lang[工具的提示语言]:语言:(zh en)" \
    '--platform[系统]:系统:_ai_toolkit_platforms' \
    "($alone)--check[只检查，不改动电脑]" \
    '--dry-run[只显示会做什么，不改动电脑]' \
    '(-y --yes)'{-y,--yes}'[不提问，用默认答案]' \
    '(- *)'{-h,--help}'[显示说明]'
}

compdef _ai_toolkit_install install.sh
