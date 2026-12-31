#!/bin/zsh
# 双击即可扫描：默认平板、300dpi 灰度、输出 PDF 到 ~/Documents
cd "$(dirname "$0")" || exit 1
/usr/bin/env python3 echo_scan.py --format pdf "$@"
status=$?
echo
if [ $status -eq 0 ]; then
  echo "扫描完成，文件在 ~/Documents 下。"
else
  echo "扫描未完成，请查看上面的提示。"
fi
read -r "?按回车键关闭窗口…"
exit $status
