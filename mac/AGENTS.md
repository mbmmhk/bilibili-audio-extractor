# Mac App 开发说明（给开发者和 AI 助手）

先读 [ARCHITECTURE.md](ARCHITECTURE.md)（模块和系统设计）和 [DESIGN.md](DESIGN.md)（界面与交互设计）。

## 分层

- **系统层**：`SonglineCore`、`SonglineAPI`、`SonglineBackend`、`SonglinePlayer`、`SonglineStore`、`SonglineState`，以及 Python 后端 `backend/`。
- **界面层**：`SonglineUI`，只放 SwiftUI 视图和纯界面状态（`UIState`：当前页面、歌词页和队列开没开、搜索词）。
- 界面只读写下面列出的状态和操作，**不在视图里发网络请求、开 `AVPlayer`、启动进程**。需要新的数据或操作时，先在系统层加接口（配测试），再在界面里用，并更新这份文件。

## 界面代码在哪

```
SonglineUI/
  DesignSystem/   Theme（颜色、尺寸、动效）、Artwork（封面缓存、取色、模糊）、Controls（按钮样式、音柱、进度环…）、Formatting
  Shell/          RootView、MainShell（侧边栏 + 内容 + 浮动播放条 + 歌词页 / 队列浮层、拖放）、UIState、Keyboard（按键和菜单命令）
  Sidebar/        侧边栏
  Playlist/       歌单页、整场时间轴
  Library/        通用歌曲列表 TrackTable、搜索页、我喜欢的歌 / 最近播放
  Player/         浮动播放条、进度条、播放队列
  NowPlaying/     歌词页
  Recognize/      识别新回放（含「这场属于合集」卡片）
  Browse/         浏览 UP 主的合集 / 系列，多选后批量识别
  Onboarding/     首次启动
  Settings/       设置窗口（⌘,）
  MenuBar/        菜单栏迷你播放器
```

App 本体（`Songline/SonglineApp.swift`）用到的公开入口：`RootView(model:)`、`SonglineCommands(model:)`、`MiniPlayer(model:)`、`SettingsView(model:)`。

## 看界面效果：截图工具

不用开窗口也能把界面画成图片（用于检查改动、给 AI 助手看）：

```bash
cd mac/Packages/SonglineKit
swift run SonglineSnapshot /tmp/a.png                               # 假数据
swift run SonglineSnapshot /tmp/a.png http://127.0.0.1:8765 \
  --job <任务 id> --play 2 --lyrics --dark                            # 真实数据、正在播第 3 首、歌词页、深色
```

其他选项：`--queue`、`--search 词`、`--page favorites|recent|recognize`、`--size 1280x800`、`--link 链接`（识别页填好链接，看「属于合集」卡片）、`--settings`（只画设置窗口）、`--browse`（浏览页）、`--browse-link 链接`（真实后端里打开这个链接的浏览页）、`--update`。
系统的实时模糊滤镜画不出来，所以需要模糊的背景都提前算好（见 `ArtworkStore.blurredImage`）。

## 界面可以用的状态和操作

全部是 `@MainActor @Observable`，直接在视图里读；要双向绑定时用 `@Bindable`。

**`SonglineAppModel`**（总入口，在 `SonglineState` 模块）
- `backend: BackendRuntime`、`library: LibraryModel?`、`player: PlayerModel?`：后端就绪前 `library` 和 `player` 为 nil，这时应显示引导页。
- `store: LibraryStore`：我喜欢的歌、最近播放（一直都有，不等后端）。
- `start()`：启动或重试后端。
- `open(link:)`：打开拖进窗口或粘贴的 B 站链接 / BV 号 / 分享文字。识别过的直接选中那张歌单，没识别过的开始识别；后端还没就绪时会先记下，就绪后再打开。`open(_ url: URL)` 用于 `songline://` 链接，App 本体已经接好。
- `openError: String?`：打开链接失败的说明，可以显示出来。
- `yieldMode: YieldMode`：设置里的「识别时」。`.auto`（你在用电脑时放慢、离开 2 分钟后全速，默认）/ `.always`（一直放慢）/ `.off`（一直全速）。直接赋值即可：会记住，并马上告诉后端。
- `tracks(for: [SavedSong]) -> [Track]`：把收藏或最近播放的歌变成能播的歌（原记录被删的会略过），再交给 `player.play(_:startAt:)`。

**`BackendRuntime.state: BackendState`**
- `.idle` / `.starting`：启动中。
- `.installing(step:progress:)`：首次安装。`step` 是可以直接显示的中文说明；`progress` 为 nil 时无法估计进度。
- `.running(URL)`：已就绪。
- `.failed(message:detail:)`：失败。`message` 给用户看，`detail` 是技术细节；`paths.log` 是日志文件。

**`LibraryModel`**（歌单，在 `SonglineState` 模块）
- `jobs: [Job]`：所有直播回放，最新的在前；识别中的会实时更新。
- `selection: Selection?`：`.recognize`（识别新回放页）或 `.job(id)`。
- `job(_ id:) -> Job?`
- `recognize(_ text:shazam:)`：可以传链接、BV 号或分享文字。一般用 `open(_:)` 更好：识别过的视频不会重复识别。
- `lyrics(for jobID:) async throws -> Lyrics`：这场回放的歌词（语音转写）。
- `search(_ query:) -> SearchResults`：跨所有歌单搜歌名、原唱、歌单标题、UP 主，空格分开的每个词都要匹配。结果里 `tracks` 是歌（歌名匹配的排前面），`jobs` 是歌单。同步返回，可以边输入边搜。
- `rerun(_:)`、`cancel(_:)`、`delete(_:)`、`refresh()`；`loadError`。
- `enqueue(_ text:shazam:)`：加进识别队列但不跳过去（批量识别用）。`activeJobs`：排队中和识别中的，按排队顺序。`latestJob(bvid:)`：某个视频最近的识别记录。
- `unseenFinished: Set<String>`：这次打开 App 后识别完、还没点开过的（侧边栏标「新」）。`onJobFinished`：有一场识别完时调用（系统通知用，App 已接好）。
- `lookup(_ link:) async throws -> LinkLookup`：链接属于哪个 UP 主、在哪个合集里，以及 UP 主有哪些合集 / 系列。`LibraryModel.isBrowseLink(_:)`：是不是 UP 主主页 / 合集 / 系列链接。

**`BrowseModel`**（浏览 UP 主的合集 / 系列，挑回放批量识别；`BrowseModel(lookup:library:)`）
- 只用 B 站公开的合集和系列列表。UP 主的全部投稿列表有风控（-352），不读、也不要绕过。
- `owner`、`sources`、`source`、`open(_ source:)`（换来源或重新加载）、`loadMore()`、`videos`、`total`、`hasMore`、`loading`、`error`。
- `groups`（按月份分组，新的在前）、`status(of:)`（未识别 / 排队第几个 / 识别中进度 / 识别完几首 / 失败）、`onlyUnrecognized`。
- 选择：`selection`、`toggle(_:extend:)`（extend = Shift 连选）、`toggleMonth(_:)`、`isMonthSelected(_:)`、`selectRecentUnrecognized(_:)`、`selectAll()`、`clearSelection()`。
- 估算：`selectedVideos`、`selectedSeconds`、`estimatedMinutes`、`estimatedMegabytes`。`shazam`：批量时要不要做指纹核对（默认不做）。
- `recognizeSelected() async -> Int`：把选中的加进识别队列（新的先识别），返回加了几场。

**`PlayerModel`**（播放）
- `current: Track?`、`isPlaying`、`elapsed`（当前这首播了几秒）、`time`（在整场回放里的位置，歌词高亮用它）。
- `mode: PlaybackMode`：`.songsOnly`（只听歌，跳过歌与歌之间的聊天，默认）或 `.wholeStream`（整场按原样播）。可以直接赋值。
- `isBetweenSongs`：整场模式下，当前这首唱完了、正在播聊天。
- `play(_ tracks:startAt:)`、`togglePlay()`、`pause()`、`resume()`、`next()`、`previous()`。
- `seek(toFraction:)`：在当前这首里拖进度；`seek(to: 秒)`：跳到回放里的任意位置（比如点歌词里的某一句）。
- 播放队列：`queue.items`、`queue.position`（正在播第几首）、`queue.upcoming`、`queue.hasNext`；`playNext(_:)`（下一首播放）、`addToQueue(_:)`、`playQueueItem(at:)`、`removeFromQueue(at:)`（正在播的那首移不掉）、`moveInQueue(from:to:)`、`clearUpcoming()`。
- 媒体键、耳机按键、控制中心和锁屏的「正在播放」已经由系统层接好，界面不用管。

**`LibraryStore`**（我喜欢的歌、最近播放，在 `SonglineStore` 模块）
- `favorites: [SavedSong]`（最新收藏的在前）、`recent: [SavedSong]`（最近播放的在前，最多 200 首）。
- `isFavorite(_ track:)`、`toggleFavorite(_ track:)`、`removeFavorite(id:)`、`clearRecent()`。播放时会自动记录最近播放。
- `SavedSong`：`title`、`artist`、`albumTitle`、`coverURL`、`duration`、`date`（收藏或播放的时间）。

**数据（`SonglineCore`）**
- `Job`：一场回放 = 一张歌单。常用：`title`、`video?.owner`、`video?.coverURL`、`stage`、`progress`、`message`、`error`、`isFinished`、`isSlowed`（正在识别歌词，并且因为你在用电脑特意放慢了）、`tracks`、`timelineText`、`createdDate`。
- `Track`：一首歌。`title`、`artist`、`start`、`end`、`duration`、`albumTitle`、`coverURL`。
- `Lyrics`：`lines`（整场的句子，按时间排好）、`lines(for: track)`（这首歌的句子）、`index(at: time, in: lines)`（`time` 时唱到第几句，没开始时为 nil）。每句是 `Segment`：`start`、`end`、`text`。
- `TimelineEntry`：`confidence`（0...1）、`sources`（`lyrics` / `shazam` / `spoken`）、`alternatives`（其他可能的歌名）。
- 工具：`formatTime(_:)`、`BiliLink.extract(from:)`、`BiliLink.looksLikeVideo(_:)`。

## 约定

- **视觉**：音乐播放器的常见布局（侧边栏、歌单页、底部播放条、歌词页）。视觉风格是我们自己的：主色用 `Theme.accent`（珊瑚粉），配色和通用组件集中在 `DesignSystem/`。不要照搬任何现有产品（包括网易云音乐）的品牌、图标、配色或素材。
- **文案**：界面文字用简体中文。
- **预览**：用 `SonglineAppModel(previewing: MockSonglineService())`，不依赖 Python 后端；改完用截图工具在浅色、深色两种模式下各看一遍。
- **交互**：新功能要同时考虑鼠标悬停、右键菜单、键盘（见 DESIGN.md 第 7 节）和动效（`Theme.Motion`）。
- **系统版本**：macOS 14 起，可以用 `@Observable`、`ContentUnavailableView`、`symbolEffect` 等。
- **并发**：Swift 6 严格并发。视图里不要做耗时操作，有需要就调用上面这些模型的 `async` 方法。

## 交付前检查

```bash
swift test --package-path mac/Packages/SonglineKit
xcodebuild -project mac/Songline.xcodeproj -scheme Songline -configuration Debug CODE_SIGNING_ALLOWED=NO build
```

两条都通过，并用截图工具看过改动的页面，才算完成。

提交信息里不要写 AI 工具的署名（不加 `Co-Authored-By` 之类的行）。
