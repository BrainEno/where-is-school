# 地图规划：学校与学校周边

英文正本：`docs/MAP_PLAN.md`（以英文为准，两份需同步更新）。

README 里的路线（教室 → 走廊 → 街道 → 居民区 → 小巷 → 操场）只是**当前切片**，不是整张地图。本文记录已有内容、已确定但未建的内容、建议新增的内容，以及只能由作者决定的内容。每一项都带一个状态标签：

| 标签 | 含义 |
|---|---|
| **已实现** | 已在仓库中，当前构建可以到达。 |
| **已确定但未实现** | 已写入 `docs/NARRATIVE_BIBLE.md` 或由作者确认，但还没有场景。 |
| **建议新增** | 本规划提出的建议，没有任何内容依赖它。 |
| **尚待作者决定** | 本规划不应替作者决定的剧情或结构。 |

本规划遵守的剧情限制：椭圆形建筑是后期出现、连接不同版本学校的结构——不出现在开场，也不是通用传送门。绿色动物的物种与结局、A/B/C 记忆的内容都尚未决定。本文没有引用手稿原文。

## 坐标系（每个地点都是独立舞台）

每个地点场景都围绕**自己的原点**搭建：坐标只在当前地点内有意义，不能跨地点比较。F10 调试小地图因此把坐标标注为「局部坐标」。运行时 `LocationHost._swap()` 在场景树中**只保留一个地点**（新场景加入与旧场景移除发生在同一个同步调用内），所以游玩中两个地点从不共存——尽管把场景文件按同一坐标系叠加时它们的范围会相交（例如叠加后 `container_yard` 的出生点落在 `teaching_block` 的包围盒内）。读小地图、出口坐标或做叠加审查时请记住这条舞台规则。

## 1. 已实现的地点

| 地点 id | 场景 | 现状 | 状态 |
|---|---|---|---|
| `classroom` | `scenes/locations/classroom/classroom.tscn` | 起点（`PlayerStart`）。手绘风格教室；醒来与自习。 | 已实现 |
| `corridor` | `scenes/locations/corridor/corridor.tscn` | 三层相连，一/二层呈对称「T」字形：南北纵翼西侧为教室（窗朝西对篮球场、门朝东进走廊），东侧玻璃窗朝东望向前操场黄土地；北端横翼同时向西、向东延伸。纵翼北端设封闭式双跑折返楼梯间（`NorthStairwell`：上跑由南向北下至 `-1.7 m` 中间平台，180° 转向后下跑由北向南直接落到一楼走廊 `-3.4 m`）。一楼完全打通并设 5 处对外出入口：东门双开大玻璃门（`EntranceToStreet` → `front_yard`）、北横翼南墙北门（`BlockNorthToYard` → `front_yard`）、北横翼北墙隐蔽铁门（`HiddenGroveDoor` → `north_grove`）、纵翼西墙红消防门（`YardDoor` → `playground`）及南侧马棚小门（`LaneDoor` → `DreamAnnex/StableYard`）。见 [CORRIDOR_ART.md](CORRIDOR_ART.md)。 | 已实现 |
| `front_yard` | `scenes/locations/front_yard/front_yard.tscn` | 第 16 轮新增，已按全校方位对齐。T 形教学楼（西及西北，北门朝南开向广场）、东侧围墙与校门（伸缩门、刷卡小门去 `street`）和东南角体育馆（`ToGym` → `gym`，门朝北）之间的黄土前操场。北横翼东侧的窄通道通往北面枯树小道。 | 已实现 |
| `north_grove` | `scenes/locations/north_grove/north_grove.tscn` | 第 26 轮，已按全校方位对齐。贴北围墙自西向东、再沿东围墙自北向南转折的镜像 L 形（`┐`）枯树小道。西通 `playground`，东通道通 `front_yard`，南侧经教学楼北横翼北墙隐蔽铁门（`HiddenGroveDoor`）直通一楼走廊 `corridor`。 | 已实现 |
| `street` | `scenes/locations/street/street.tscn` | 第 16 轮起只能从校门旁的小门出来。西侧是围墙，南端是校门，墙脚一道象牙色墙裙；墙那边是前操场的土地、枯树和带铁栅窗的教学楼，远远立着，走不过去。路面中线断断续续、斑马线少一道，东侧是玫瑰色住宅楼和赭黄色商店，楼梯通往住宅楼的过道。学校一侧路缘下是一条明沟：沟壁有衬砌，水面映着一条发白的天空，靠马路一侧是干裂的裸土，从斑马线到校门一段盖着预制盖板，井盖比流向它的水还高。道路北端直接伸进铺平的天空，那里立着一块空白路牌，水沟的延长线上立着一块淡黄色的肋板。第 34 轮：北端补齐——住宅楼在前脸背后补出两个山墙和背墙，围合成一栋楼；校园后墙从街边那截继续往北接到楼西墙；商店以北的人行道上停着锈集装箱（两扇门关着）和摞起的三个大卡车轮胎，西侧校墙外焊了健身单杠（检视文案占位，issue #431）；空白路牌挪到住宅楼以东、楼的另一侧。 | 已实现 |
| `residential` | `scenes/locations/residential/residential.tscn` | 三栋颜色都有点“不对”的楼（黄、玫瑰、灰绿）围成的院子；滑梯、花坛、晾衣绳、长椅、椅子、绿色动物；粉笔跳房子，其中一格被画了两次；楼顶有水箱和一根歪的天线；北楼有一扇不在窗格网格上的长条亮窗。 | 已实现 |
| `alley` | `scenes/locations/alley/alley.tscn` | 两堵冷蓝色、带雨痕的墙夹着 7 米宽的巷子；西墙越过压顶继续往上，并向巷内倾斜；有一个带检修门的凹口；装着椅子的垃圾箱；通往操场的门，门后是光；近处尺度不对的剪影屋顶。 | 已实现 |
| `playground` | `scenes/locations/playground/playground.tscn` | 操场（重点地点），已按全校方位统一到教学楼西侧：南北向水泥篮球场，东侧为教学楼西外墙及朝西红消防门（回一楼 `corridor`），东北角器材棚，南邻蓝色集装箱（朝西），西/西南为仙人掌土坑与跳绳小女孩、户外健身器材，西北角为建造中的大楼（`BuildingSite` 平移至西北），南侧小铁门去小巷，北侧去集装箱堆场，东北通枯树小道。 | 已实现 |
| `laboratory` | `scenes/locations/laboratory/laboratory.tscn` | 01 折墙后。冷色工作间，有两个嵌入台面的盆、有承托的玻璃器皿和运转中的混料机。九处检视，原路回到凹口。 | 已实现 |
| `restroom` | `scenes/locations/restroom/restroom.tscn` | 01 西端。两只洗手池、一开一闭的隔间、地漏旁补过的砖。三项可选观察，回同一层门口。 | 已实现 |
| `staff_office` | `scenes/locations/staff_office/staff_office.tscn` | 03 东端。无人值守的办公桌、收发格与钥匙板。三项可选观察，回同一层门口。 | 已实现 |
| `restroom_02`, `restroom_03` | `scenes/locations/<id>/<id>.tscn` | 02、03 东端的普通厕所；从原门返回，不必检定。 | 已实现 |
| `archive`、`plan_room`、`projection_room`、`computer_room`、`vacant_office`、`principal_office` | `scenes/locations/<id>/<id>.tscn` | 每层两间可选房；门前观察与细察／推演检定，室内才显示对应错位。位置见 [CORRIDOR_ART.md](CORRIDOR_ART.md)。 | 已实现 |
| `container_yard` | `scenes/locations/container_yard/container_yard.tscn` | 学校北栅栏后的堆场，从操场蓝色集装箱后面剪开的铁丝网进去（第 13 轮）：堆成通道网格的集装箱、卡车、轮胎坡道、堆场办公室和灯架，远景是货堆与吊车。出口回操场，另一头去港口。 | 已实现 |
| `port` | `scenes/locations/port/port.tscn` | 第 14 轮。堆场里那辆卡车再往里：世界的边缘，水面就是铺平的天空。一个出口回堆场。 | 已实现 |
| `site_interior` | `scenes/locations/site_interior/site_interior.tscn` | 操场西缘之外的未完工建筑核心，由 `SiteGate` 或 `SiteClimb` 进入：浇筑好的底板、Vortex 网格、成排带浇筑混凝土的电梯井核心筒。`site_key`、`site_ladder` 两处检视；门厅门（`site_porch_locked`，解锁前锁着）回操场。 | 已实现 |
| `gym` | `scenes/locations/gym/gym.tscn` | 第 27–29 轮，已迁至 `front_yard` 东南角。馆内：架在基座上的地板、球场划线、四层看台、舞台、垫子、球笼、记分牌。从前操场东南角直接进出（`front_yard_to_gym` ↔ `gym_to_front_yard`）。 | 已实现 |

室外改造的前后截图：`docs/screenshots/map_art/before/` 与 `after/`（由 `.github/workflows/location-art-capture.yml` 在 CI 中拍摄）。

## 2. 当前连接

```mermaid
flowchart LR
  classroom["教室（起点）"]
  corridor["走廊"]
  front_yard["前操场"]
  street["街道"]
  residential["居民区院子"]
  alley["小巷"]
  playground["操场"]
  north_grove["枯树小道"]
  laboratory["实验室 / 01 凹口"]
  restroom["厕所 / 01 西端"]
  staff_office["教师办公室 / 03 东端"]
  container_yard["集装箱堆场"]
  port["港口 / 世界的边缘"]
  site_interior["工地内部 / 未完工核心"]
  gym["体育馆"]
  endcard(["本构建结束"])

  classroom -- "classroom_door → FromClassroom" --> corridor
  corridor -- "back_to_classroom → FromCorridor" --> classroom
  corridor -- "teaching_entrance_to_street → FromCorridor" --> front_yard
  front_yard -- "front_yard_back_inside → FromTeachingEntrance" --> corridor
  front_yard -- "front_yard_to_street → FromCorridor" --> street
  street -- "street_back_to_school → FromStreet" --> front_yard
  corridor -- "block_north_to_yard → FromBlockNorth" --> front_yard
  front_yard -- "front_yard_north_inside → FromBlockNorth" --> corridor
  corridor -- "corridor_to_grove → FromCorridor" --> north_grove
  north_grove -- "north_grove_to_corridor → FromNorthGrove" --> corridor
  corridor -- "to_schoolyard → FromCorridor" --> playground
  front_yard -- "front_yard_to_grove → FromFrontYard" --> north_grove
  north_grove -- "north_grove_to_front_yard → FromGrove" --> front_yard
  north_grove -- "north_grove_to_playground → FromGrove" --> playground
  playground -- "playground_to_grove → FromGrove" --> north_grove
  playground -- "pg_to_corridor → FromSchoolyard" --> corridor
  street -- "street_to_residential → FromStreet" --> residential
  residential -- "res_back_to_street → FromResidential" --> street
  residential -- "res_alley_end → FromCourtyard" --> alley
  alley -- "alley_back_to_courtyard → FromAlley" --> residential
  alley -- "alley_to_playground → FromAlley" --> playground
  playground -- "pg_back_to_alley → FromPlayground" --> alley
  corridor -- "to_laboratory → FromCorridor" --> laboratory
  laboratory -- "laboratory_to_corridor → FromLaboratory" --> corridor
  corridor -- "to_restroom → FromCorridor" --> restroom
  restroom -- "restroom_to_corridor → FromRestroom" --> corridor
  corridor -- "to_staff_office → FromCorridor" --> staff_office
  staff_office -- "staff_office_to_corridor → FromStaffOffice" --> corridor
  playground -- "pg_container_yard → FromPlayground" --> container_yard
  container_yard -- "cy_back_to_playground → FromContainerYard" --> playground
  container_yard -- "cy_to_port → FromContainerYard" --> port
  port -- "port_back_to_container_yard → FromPort" --> container_yard
  playground -- "pg_site_gate → FromPorch" --> site_interior
  playground -- "pg_site_climb → FromPorch" --> site_interior
  site_interior -- "site_interior_porch_door → FromSite" --> playground
  front_yard -- "front_yard_to_gym → FromFrontYard" --> gym
  gym -- "gym_to_front_yard → FromGym" --> front_yard
  playground -- "pg_gap_in_fence（里程碑 end.slice）" --> endcard
```

以上全部：**已实现**。整张图是一个环（学校 → 镇上 → 经操场回到学校）：从外面走到的操场，就是走廊背后的那个操场——这是当前切片唯一的空间意外。

## 3. 地标

| 地标 | 位置 | 作用 | 状态 |
|---|---|---|---|
| 红色消防门和下行楼梯 | 走廊，一层东翼 | 操场入口和返程平台 | 已实现 |
| 玻璃后的球场、篮架和器材棚 | 走廊，操场侧 | 走到操场之前就能看到同一个操场 | 已实现 |
| 立在天空里的空白路牌 | 街道北端之外 | 不用墙也能标出可走范围的尽头 | 已实现 |
| 围墙、校门，墙那边的教学楼 | 街道西侧 | 人在校外，学校依然在场 | 已实现 |
| 伸缩门、小门和刷卡机 | 前操场东侧 | 出去的路只容一个人 | 已实现 |
| 黄土上的枯树 | 前操场 | 教学楼两边都是操场，什么也不长 | 已实现 |
| 小道的铁栏杆与枯树 | 北面枯树小道 | 贴着墙、一棵一棵往里绕的窄道 | 已实现 |
| 不在网格上的长条亮窗 | 居民区北楼 | 普通楼里唯一不对劲的地方 | 已实现 |
| 水箱、歪天线 | 居民区楼顶 | 轮廓；从高处一看就是住宅 | 已实现 |
| 倾斜的西墙、门后的光 | 小巷 | 收窄；巷子尽头的目标 | 已实现 |
| 围栏缺口 | 操场北侧 | 当前切片的结尾 | 已实现 |
| 沉入天空的围栏、灯杆、椅子 | 操场西侧远景 | 不连续的边界；不对的尺度；等待 | 已实现 |
| 椭圆形建筑 | 未放置 | 后期出现、连接不同版本学校的结构 | 已确定但未实现；位置与时机：尚待作者决定 |

## 4. 本次审查发现的问题

| 问题 | 说明 | 状态 / 建议 |
|---|---|---|
| 未使用的出生点 `playground/FromSchool` | 没有出口指向它；与 `FromCorridor` 几乎重复 | 建议新增：删除，或留给将来从教学楼内部进入操场的门 |
| `residential/FromStair` 在一个只能看的平台上 | 西侧楼梯目前不通往任何地方 | 建议新增：这段楼梯是“楼上住户”（第 6 节）的天然入口；在那之前保持不用 |
| 提示不符：小巷 → 院子显示“回到街上” | 复用了 `prompt.back_to_street` | 已实现：新增 `prompt.back_to_courtyard`（两种语言），`alley_back_to_courtyard` 改用它 |
| 回到学校 | 前操场的玻璃门出口用 `prompt.back_inside`，回到 01 玻璃门内；街上的小门用 `prompt.back_to_school`，回到前操场。 | 已实现 |
| 提示：院子 → 小巷显示“继续走”（`prompt.milestone`） | 键名来自小巷还是终点的时候 | 建议新增：改键名，文字可以不变 |
| 目标文字是氛围性的（“没有什么要求你去任何地方”） | 有意为之，不承担引路功能 | 保留；是否有地点需要明确目标：尚待作者决定 |
| 走廊与街道都是单面舞台 | 镜头永远看不到街道东侧、走廊西侧 | 对等距跟随镜头可以接受；新房间也按同样视角制作 |
| 扩展教学楼 | 原教室可进入；三层相通，新增教室可从高窗观察 | 扩楼已实现，更多可进入房间见第 5 节 |
| 剧情状态全是“到达”标记 | `left_classroom`、`left_school`、`*_arrived`；没有标记改变空间 | 尚待作者决定：哪些空间在返回时会变化（见第 7 节） |

## 5. 校园内部扩展

```mermaid
flowchart TB
  classroom["教室"] --> corridor["走廊"]
  corridor --> stairs["楼梯间（上/下）"]
  stairs --> upper["楼上走廊"]
  upper --> otherclass["其他教室"]
  upper --> office["教师办公室"]
  stairs --> ground["一楼连接空间"]
  ground --> lab["实验室"]
  ground --> toilets["厕所"]
  ground --> gym["体育馆"]
  ground --> playground["操场"]
  stairs -. "未完成的一段楼梯" .-> unfinished["未完成的楼梯间"]
  upper --> bio["生物教室（美术圣经地点研究）"]
  bio -. "窗帘：坠落" .-> playground
  bio -. "后门：悬空楼梯" .-> stairs
```

| 空间 | 叙事功能 | 探索目的 | 独立场景 / 区域 | 状态 |
|---|---|---|---|---|
| 楼梯间 | 学校竖向连接点；楼层第一次对不上 | 可上下，半平台横向错位 | 两条楼梯在 `corridor` 场景内连续连接 | 已实现 |
| 楼上走廊 | 重复却不完全一致 | 五间教室、转角、重复门牌 | 位于 `corridor` 内，无需切换场景 | 已实现 |
| 其他教室 | 看起来相像但不相同 | 跳起来观察内部；开门进入是另一项功能 | 高窗后的浅进深桌椅布景 | 部分实现 |
| 教师办公室 | 没有人的权威；未填完的日常文书 | 值日表底稿、收发格与空钩；不推断操场轮值表的来处 | 03 东端，`staff_office` | 已实现 |
| 实验室 | 采用独立色系的工作间 | 九处可选检视，不增加目标 | 01 凹口，`laboratory` | 已实现 |
| 厕所 | 失修，不解释异常 | 蹲便、小便池、积水、苍蝇；保留洗手池、插销和地漏的检视 | 01 西端及 02、03 东端 | 已实现 |
| 校准片后的六间房 | 校准不等于相信地标 | 找门上成对的痕迹，检定或手动校准；进屋后看它怎样失配 | 每层两间，从各自原门返回 | 已实现 |
| 体育馆 | 叙事圣经列出的候选空间 | 尚未排入路线 | 独立场景（第 28 轮起可从小道/前操场进出） | 部分实现（馆内已建；叙事未接入） |
| 未完成的楼梯间 | 叙事圣经列出的候选空间 | 一段到头就断的楼梯；一个往外看的位置 | 楼梯间场景的区域 | 已确定但未实现（候选） |
| 一楼连接空间 | 连接楼梯、房间和操场的 `FromSchool` 出生点 | 让 `FromSchool` 有用 | 独立场景或楼梯间的区域 | 建议新增 |

### 美术圣经中已批准的地点研究

`docs/ART_BIBLE.md`（“后现代空间语言与视觉多元”一节，在本规划开始后合入 main）列出了已批准的创作方向。它们是探索方向，不是已实现内容；本规划只在美术圣经说到的范围内安排它们。

| 研究 | 对地图的影响 | 独立场景 / 区域 | 状态 |
|---|---|---|---|
| 生物教室：蓝帘遮住西墙的断口 | 从楼上教室通往 `playground` 的单向路线，与走廊、操场的普通入口分开 | 现有 `classroom` 与 `playground` 场景 | **已实现：** 细察检定失败失足，落在 `FromSchool` 并伤脚；成功留在楼上，之后可主动下落。两个分支都落在箱顶，并可顺铁梯下到操场。 |
| 生物教室：打开后门，是悬在教室里的楼梯 | 一条与建筑不相容的垂直连接 | 生物教室内的区域 | **已在 #159 中从 `classroom` 撤下**：后门（东墙靠后的白色门 `WallEast/RearDoor`）从来不会打开，“除非使用特殊的手段”，教室里不放置楼梯。特殊手段是什么、楼梯放在哪里：尚待作者决定 |
| 镜面爬行通道或管道 | 两个地点之间的狭窄连接 | 简短的独立场景 | 已确定但未实现；连接哪里：尚待作者决定 |
| 操场上不可能出现的动物（例如鳄鱼、狮子） | 操场里的“住客”，平静呈现，不是战斗 | 在 `playground` 内（操场中央留给事件） | 已确定但未实现；与绿色动物的关系：尚待作者决定 |
| 拥有自己媒介的实验室 | 01 的可选岔路，采用冷色调与器械布景 | `laboratory` | 已实现 |

### 学校布局（第 25 轮，作者的规划）

作者设想的校园：教学楼在学校围墙之内（可以有一边开口）；东边的黄土前操场（`front_yard`）和西边的球场（`playground`）都保持原样。教学楼北面是一条很窄的枯树林小道，两侧铁栏杆隔开，呈镜像的 L 形：从前操场校门的左边往北，再沿北墙往西，通到球场并继续往北。南面放运动器材（从球场移过去）。其他地方是体育馆等学校建筑。

| 阶段 | 内容 | 状态 |
|---|---|---|
| 1 | 从蓝色楼梯下到 01，朝东的双开大玻璃门；点击后人站在门外台阶上，自动走下台阶到黄土操场。02 的出校门三级台阶和门外的小院已拆除；01 走廊西端新开一扇普通小门，直通马厩小巷。见 [CORRIDOR_ART.md](CORRIDOR_ART.md) 第 25 轮。 | 已实现 |
| 2 | 教学楼外的学校围墙，以及北面枯树林作为新的可行走地点，连接两个操场。第 26 轮：北墙两段与枯树小道已建，门廊台阶旁的栏杆缺口已补。第 34 轮：小树林定位为教学楼背后的那条窄道——前操场经窄通道与墙门进出，不再从校门旁绕。 | 已实现 |
| 3 | 运动器材移到南面、体育馆、与地图对齐的远处建筑 | 已实现（第 27 轮：器材室、教学楼北门、南侧远景一排排对齐；第 28-29 轮：体育馆内部落地、器材室以南立起更衣室、土操场上画出跑道白线圈——地板落在台基上，球场线、四层看台、舞台、垫子与球架、记分牌，校墙北段开了馆门，与小道东腿相接） |

## 6. 校园周边扩展

| 空间 | 叙事功能 | 探索目的 | 独立场景 / 区域 | 状态 |
|---|---|---|---|---|
| 楼上住户（经 `residential/FromStair`） | 普通住宅楼的内部 | 一个楼梯平台，一扇开着的门 | 独立场景 | 建议新增 |
| 商店内部（街道） | 卷帘门半开的日常 | 一个柜台 | 街道场景的浅区域 | 建议新增 |
| 集装箱堆场 | 叙事圣经列出的候选空间 | 从高处看像迷宫一样的集装箱通道 | 独立场景（`container_yard`） | 已实现（第 13 轮；从操场蓝色集装箱后面剪开的铁丝网钻过去） |
| 类似港口的区域 | 叙事圣经列出的候选空间 | 世界的边缘；把水面当作铺平的天空 | 独立场景（`port`） | 已实现（第 14 轮；爬进堆场里那辆卡车上开往码头的货柜） |
| 街道北段（空白路牌之外） | 不再延续的城镇 | 走着走着走进天空 | 街道场景的延伸 | 建议新增；是否可走：尚待作者决定 |

## 7. 将来的不稳定 / 非欧几里得连接

以下只是“连接可以怎样出错”的建议，不代表一定要这样做。

| 想法 | 实现方式（符合场景切换事务） | 状态 |
|---|---|---|
| 操场门通往的不是同一个操场 | 出口的 `destination_scene` 受标记控制 | 建议新增 |
| 楼梯间往下比往上多一层 | 两个楼梯间场景的出口不对称地互相指向 | 建议新增 |
| 某个标记之后从街道回到走廊，走廊变了 | 场景变体，或由状态控制走廊内的可见性 | 建议新增 |
| 生物教室的窗帘：从楼上坠落，落进操场 | 穿过墙上断口，单向落在箱顶（`FromSchool`），再从铁梯下地 | 已实现（见上方地点研究） |
| 椭圆形建筑作为不同版本学校交汇的地方 | — | 作为后期结构：已确定但未实现；位置、入口和规则：尚待作者决定 |

以上都必须在现有场景切换事务之内完成，每个地点保持一个 `NavigationRegion3D`；都不需要传送门系统。

## 8. 当前区域的叙事功能与探索目的

| 区域 | 叙事功能 | 探索目的 | 状态 |
|---|---|---|---|
| 教室 | 醒来；看似平常的一天 | 课桌、黑板、门 | 已实现 |
| 走廊 | 离开；第一次出现不对的透视 | 布告栏、广播、清洁车、玻璃、在窗边等待；折梯与实验室回角的检修钮 | 已实现 |
| 前操场 | 出了楼，还在墙里 | 枯树、关着的伸缩门、刷卡机 | 已实现（检视正文：尚待作者决定） |
| 街道 | 在校外，但学校仍是最大的东西 | 告示杆、垃圾桶、摄像头、水洼 | 已实现 |
| 居民区 | 偶然听见的别人的家常 | 动物、污渍、晾晒的衣服、椅子 | 已实现（动物的作用：尚待作者决定） |
| 小巷 | 压迫；路在收窄 | 垃圾箱和里面的椅子、告示、检修门 | 已实现 |
| 操场 | 等待；开阔的舞台 | 搭扣、值日表、被挪动的篮架、盖章的标签；缺口 | 已实现（操场中央留给事件） |

[两个检修按钮](CORRIDOR_ART.md#service-controls-and-the-edge-of-the-set) 是已有走廊内的小事件，不是新的地图连接。折梯挡墙升起后可以看见另一截楼梯，护栏仍不打开；01 层试铃登记牌会延迟翻出一块空白。街道南端以实物护栏标出路面尽头，其他边缘意外跌落时可在原场景恢复。

## 9. 独立场景还是同一场景内的区域

上文采用的规则：空间有自己的出口、自己的镜头问题或自己的剧情状态时，做**独立场景**；如果只是走廊边上、从一扇门进出的浅房间，就做**区域**。每个独立场景都要在 `data/story/locations.json` 中登记，有一个 `NavigationRegion3D`，出生点命名为 `From<来源>`，出口提示写明通往哪里。

## 10. 分阶段开发顺序

```mermaid
flowchart LR
  p0["阶段 0（本 PR）：4 个地点的舞台化 + 操场远景；测试；本规划"] --> p1
  p1["阶段 1：修正提示与出生点（第 4 节）；把 tests/location_art_test.gd 登记进 CI"] --> p2
  p2["阶段 2：楼梯间 + 楼上走廊（复用走廊套件）"] --> p3
  p3["阶段 3：一个候选房间（实验室、厕所或体育馆，由作者选）"] --> p4
  p4["阶段 4：一个周边空间（集装箱堆场或港口，由作者选）"] --> p5
  p5["阶段 5：第一个不稳定连接（第 7 节）；作者确定位置后再做椭圆形建筑"]
```

| 阶段 | 内容 | 状态 |
|---|---|---|
| 0 | 走廊、街道、居民区、小巷舞台化；操场远景新增；`tests/location_art_test.gd`；本规划 | 已实现（本 PR） |
| 1 | 提示键、未使用的出生点、新测试登记进 CI | 建议新增 |
| 2 | 楼梯间和上层走廊 | 已实现：三层、共用折梯与保留的环路，见 [CORRIDOR_ART.md](CORRIDOR_ART.md) |
| 3 | 第一批候选房间 | 已实现：实验室、厕所；教师办公室也是可选支路。体育馆和后续房间排序未定。 |
| 4 | 第一批周边空间 | 已实现：集装箱堆场（第 13 轮）和它后面的港口（第 14 轮）；台词仍待作者撰写 |
| 5 | 不稳定连接；椭圆形建筑 | 建议新增 / 尚待作者决定 |

## 测试

`tests/location_art_test.gd` 检查纯美术舞台节点：不加碰撞体，保留旧灰盒区域的碰撞体数量、原有出生点、出口与交互物；描边路径有效，出口可达，贴图尺寸受限，不挡跟随镜头。教学楼的新增结构由 `tests/corridor_art_test.gd` 单独验证，后者已登记为主 Godot 工作流的 `corridor_art`。舞台测试仍由 Location art capture 运行，登记进主工作流是独立事项。

重新生成顺序：

```sh
python3 scenes/environment/props/stage_art/source/paint_stage_textures.py
python3 scenes/environment/props/stage_art/source/paint_street_ditch.py
python3 scenes/environment/props/stage_art/source/paint_front_yard.py
python3 tools/build_outdoor_locations.py front_yard street residential alley playground
python3 scenes/environment/props/playground_art/source/build_playground_art.py
python3 scenes/environment/props/stage_art/source/build_stage_art.py
```

前操场、街道、住宅庭院和巷道的舞台脚本可重复运行；前操场的网格（`front_yard_meshes.py`）也由它写出。教学楼请单独执行 `python3 tools/build_teaching_block.py`。
