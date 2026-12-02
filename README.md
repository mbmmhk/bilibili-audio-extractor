# Songline · B 站歌单时间轴

[![CI](https://github.com/mbmmhk/bilibili-audio-extractor/actions/workflows/ci.yml/badge.svg)](https://github.com/mbmmhk/bilibili-audio-extractor/actions/workflows/ci.yml)

输入一个 B 站视频链接，输出视频里唱了哪些歌、每首在什么时间。适合翻唱、弹唱、直播回放这类视频。

```
00:01:00  风月吻眉梢 - 礼越        可靠  歌词+指纹
00:08:41  爱的华尔兹 - 俞灏明      可靠  歌词+口播
00:13:18  当初的我们 - 大壮        可靠  歌词+口播
...
```

## 工作原理

翻唱、弹唱的录音和原唱不同，单靠"听歌识曲"（音频指纹）识别不出来，所以组合了几种线索：

1. **转写**：用 Whisper（Apple Silicon 上跑 MLX 版本）在本地把音频转成文字，歌词和聊天都会被转写出来。1 小时音频大约需要 2 分钟。
2. **歌词检索**：每 15 秒取一个 30 秒的窗口，拿里面的句子去网易云曲库按歌词搜索；再算这些句子有多大比例出现在候选歌的歌词里。唱歌时这个比例很高，聊天时很低，所以同一个分数既能认出是哪首歌，也能区分唱歌和说话。
3. **合并成时间线**：连续命中同一首歌的窗口合并成一个时间段（中间有短暂聊天也不会被拆开），并按歌词把开始和结束时间向两边延伸。歌名在所有命中结果里投票选出，排除那些用歌词当歌名的 DJ 版、翻唱版。
4. **交叉核对**：
   - **口播**：主播说过的"下一首是……"或观众点的歌名
   - **音频指纹**：主播常用原版伴奏，所以 Shazam 也能命中。它还会扫一遍歌词没覆盖到的长空白段，补上漏掉的歌。

识别结果会边转写边显示，全部转写完后再整体校正一遍。

## 安装

只支持 **Apple Silicon（M1/M2/M3/M4 芯片）的 Mac，macOS 14 以上**，因为语音识别用的是 Apple 的 MLX。

打开「终端」（在启动台里搜"终端"），粘贴下面这一行，回车：

```bash
curl -fsSL https://raw.githubusercontent.com/mbmmhk/bilibili-audio-extractor/master/install.sh | bash
```

它会下载最新的 Songline，装进「应用程序」并打开。也可以到 [Releases](https://github.com/mbmmhk/bilibili-audio-extractor/releases) 手动下载 `.dmg`，把 Songline 拖进「应用程序」（第一次打开时要在「系统设置 → 隐私与安全性」里点「仍要打开」）。

- 第一次打开会自动准备 Python 环境，并下载约 1.6 GB 的语音模型，窗口里有进度。不需要另外装 Python 或 ffmpeg。
- **更新**：有新版本时 App 会在侧边栏提示，点「更新并重启」就行（也可以在菜单「Songline → 检查更新…」里手动检查）。重新运行上面那条命令也能更新。识别记录、收藏都会保留。
- **卸载**：把 Songline 从「应用程序」拖进废纸篓，再删掉 `~/.songline`（识别记录）和 `~/Library/Application Support/Songline`（运行环境、收藏）。
- 以前装过网页版（`~/Songline` 和桌面上的 `Songline.command`）的，运行这条命令会自动换成 App，原来的识别记录在 App 里都能看到。

## 使用

把 B 站视频链接粘贴进 Songline（或者直接拖进窗口），就会开始识别。支持完整链接、BV 号、b23.tv 短链和 App 里「分享」复制出来的整段文字；多 P 视频在链接里带上 `?p=2`。识别过的视频会直接打开结果。

- **一次识别好几场**：贴的视频属于某个合集，或者 UP 主有合集 / 系列时，下面会出现一张卡片，点「浏览全部回放」就能按月份看到所有回放和识别状态，勾选几场后一起识别（新的先识别，识别中的显示在侧边栏，识别完会发通知）。也可以直接贴 UP 主主页、合集或系列的链接。只支持 B 站公开的合集和系列；UP 主没放进合集或系列的视频，还是要一场一场贴链接。
- 认出来的歌边转写边出现，1 小时的视频大约 3～5 分钟。每场回放就是一张歌单，可以直接播放、收藏、只听歌（跳过聊天）。
- 标着「待确认」或「可能是放的歌」的，点一下标签就能听一听、改歌名和起止时间，或者从歌单里移除。
- 「可能是放的歌」：识别完会比对每首歌的声音和主播的声音，不像主播本人唱的（背景音乐、放的原唱）会标出来，只提示，不会自动删掉。

**在 B 站上一键识别**：在浏览器里新建一个书签，网址填下面这一行。以后在 B 站看视频时点一下这个书签，就会交给 Songline 识别。

```
javascript:location.href='songline://open?url='+encodeURIComponent(location.href)
```

## 开发

Mac App 的开发说明见 [mac/README.md](mac/README.md)。识别后端在 `backend/`，用 [uv](https://docs.astral.sh/uv/) 管理：

```bash
cd backend
uv sync
uv run pytest                                  # 跑测试
uv run python eval/run_eval.py -v              # 用手工核对过的歌单给识别结果打分
```

`eval/truth.json` 是三个直播回放的人工核对歌单。评测直接用本机已缓存的转写（`~/.songline/audio`），所以要先用 App 或命令行把这三个视频识别一遍。改匹配逻辑前后各跑一次，就能看出准确率是升了还是降了。

不开 App，也可以在终端里直接出结果：

```bash
uv run songline run "https://www.bilibili.com/video/BV1zgWq6eEQT"   # 打印成表格
uv run songline run BV1zgWq6eEQT --no-shazam                        # 不做指纹核对，更快
uv run songline run BV1zgWq6eEQT --json > 歌单.json                  # 输出 JSON
```

### 发布

- 每次合并到 master，CI 会自动打包，更新 [mac-latest](https://github.com/mbmmhk/bilibili-audio-extractor/releases/tag/mac-latest)，一键安装和更新用的就是它。
- 正式版本：打一个版本号标签推上去（`git tag v0.1.0 && git push origin v0.1.0`），CI 会发布带版本号的 Release。
- 每个 PR 的 CI 也会打一个 `.dmg`，在运行页面的 Artifacts 里，可以下载下来试用。

### 常见问题

- **视频需要登录才能看 / 下载失败**：设置下面的 `SONGLINE_BILI_SESSDATA`。
- **识别不全或歌名不对**：可以打开「音频指纹交叉核对」再识别一次；纯伴奏、没有歌词的段落本来就很难认出来，见「已知局限」。
- **出问题了想看日志**：`~/Library/Application Support/Songline/backend.log`。

### 配置（环境变量）

命令行版在命令前面加上就行，例如 `SONGLINE_DATA=~/songline-data uv run songline run BV…`。

| 变量 | 默认值 | 说明 |
|---|---|---|
| `SONGLINE_DATA` | `~/.songline` | 数据目录：音频、转写缓存、任务数据库 |
| `SONGLINE_WHISPER_MODEL` | `mlx-community/whisper-large-v3-turbo` | 语音识别模型 |
| `SONGLINE_CHUNK_SECONDS` | `600` | 分段转写的长度，决定进度和结果多久刷新一次 |
| `SONGLINE_BILI_SESSDATA` | — | 可选，B 站登录 cookie，用于需要登录才能看的视频 |
| `SONGLINE_VOICE_CHECK` | `1` | 设成 `0` 就不做「可能是放的歌」的声音比对 |
| `SONGLINE_YIELD` | `auto` | 后端启动时的默认值，App 里在「设置 → 识别时」改。识别时给你让路：`auto` 你在用电脑时降到后台优先级（不卡，但慢一些），离开 2 分钟后全速；`always` 一直在后台；`off` 一直全速 |

## 项目结构

```
backend/src/songline/
  bili.py         链接解析（BV / av / b23.tv / 分P）、视频信息、只下载音频轨
  audio.py        ffmpeg 解码、截取片段
  transcribe.py   Whisper 分段转写
  lyrics.py       网易云歌词搜索；找原唱（originSongSimpleData）
  matcher.py      核心：滑动窗口 → 打分 → 合并 → 投票选歌名 → 延伸边界 → 口播加分
  fingerprint.py  Shazam 核对，补上歌词漏掉的歌
  voice.py        声纹比对，标出不像主播本人唱的歌
  priority.py     你在用电脑时把识别降到后台优先级，离开后全速
  pipeline.py     串起全流程，汇报进度
  jobs.py         SQLite 任务存储、单 worker 队列、实时事件推送
  api.py          FastAPI 接口 + SSE 推送（Mac App 用）
  cli.py          songline run / serve / setup
mac/              原生 Mac App（SwiftUI），见 mac/README.md
```

## 已知局限

- 歌词检索和 Shazam 用的都是非官方接口，随时可能变动或限流。所有查询结果都缓存在 `cache.db`。
- 冷门歌的纯器乐演奏（没有歌词，曲库里也没有）认不出来。
- "原唱"一栏用的是网易云标注的原曲；没有标注时，取同名歌里热度最高的版本，偶尔会是翻唱版。
- 目前只支持 Apple Silicon。转写模块有单独的接口，以后可以接入 faster-whisper 来支持其他平台。
