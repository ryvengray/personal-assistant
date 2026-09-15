# 离线中英词典

## 使用

输入 `translate ` 后，在同一输入框里继续输入：

- `translate apple`：英译中、词库音标、双语例句。
- `translate 苹果`：中译英，关联英文词条时提供英文音标。
- `translate by the way` / `translate 顺便`：已收录短语、中文词语。

输入后 120ms 自动查询，↑↓ 切换词条，回车确认补全词条。
复制译文、复制双语例句均在结果区完成。例句作者链接会打开浏览器，其余查询无需联网。
Esc 依次清除待查询内容、退出翻译命令、隐藏窗口。
不调用在线翻译或语言模型；未收录的表达明确提示，不生成音标或例句。
短语覆盖取决于词库，不支持任意句子机器翻译。

## 数据与许可

| 表 | 来源 | 许可 |
| --- | --- | --- |
| english / forms | [ECDICT](https://github.com/skywind3000/ECDICT) | 仓库标注 MIT |
| chinese | [CC-CEDICT](https://www.mdbg.net/chinese/dictionary?page=cc-cedict) | CC BY-SA 4.0 |
| examples / examples_fts | [Tatoeba](https://tatoeba.org/en/downloads) | CC BY 2.0 FR，保留作者和句子 ID |

资源随应用打包到 `Contents/Resources`；版本、数量、下载地址与文件哈希位于 `dictionary-manifest.json`。
设置页可查看数据来源说明。中文词表派生数据继续采用 CC BY-SA 4.0。
ECDICT README 提到汇集及抓取多个资料源，仓库 MIT 声明不等于已逐一核实上游词条授权。公开分发/商用前仍需审查来源；当前用于用户自己的本地助手。

例句是含有当前词语的语料，不保证与当前释义完全对应；展示两条短句，未人工逐条校订。
中文词条里的英文表达只有能精确关联英文词典时才有音标。

## 构建词库

开发时需要网络，应用运行时不需要。Python 3.11+，仅标准库。

```sh
python3 macOS/Scripts/build_dictionary.py \
  --cache /private/tmp/assistant-dictionary-sources \
  --output macOS/PersonalAssistant/Resources/dictionary.sqlite
```

脚本保留原始下载、完整性检查失败的文件；数据库在缓存目录构建并通过 SQLite 完整性检查后原子替换。
原始导出地址可能更新；同一缓存目录复用同一版本，新的缓存目录下载新版本。实际源文件哈希写入 manifest。

## 回归检查

```sh
swiftc -module-cache-path /private/tmp/assistant-check-modules \
  macOS/PersonalAssistant/Services/Translator.swift \
  macOS/Tests/DictionaryChecks.swift -o /private/tmp/assistant-dictionary-check
/private/tmp/assistant-dictionary-check macOS/PersonalAssistant/Resources/dictionary.sqlite
```
