# 本地引擎桥接契约

当前是认证、聊天及更新/社群/前台通话的研发契约，`bridgeAbiVersion = 7`。权威关联与业务状态来自 `wa-engine`，ArkTS 只保存展示快照和系统媒体资源。协议 revision 固定为 `edaa64b68d0de24bdb6848b98a824a32e276c55c`。接口接入及编译不代表真实账号互通已验收。

| NAPI 导出 | 返回 | 语义 |
| --- | --- | --- |
| `getEngineInfo()` | `NativeEngineInfo` | 本地实现与 ABI 信息；`pairingAvailable` 表示已编入真实配对实现，不代表账号已验证 |
| `initialize(dataDir, deviceProfile)` | `Promise<NativeAccountSnapshot>` | 打开应用沙箱内协议存储并注入本机设备画像；不会自行把账户标为在线 |
| `getSnapshot()` | `Promise<NativeAccountSnapshot>` | 查询当前 Rust 运行时状态 |
| `connect()` | `Promise<NativeAccountSnapshot>` | 启动真实协议连接并恢复已有设备会话 |
| `beginPairing(phoneNumber)` | `Promise<NativeAccountSnapshot>` | 空字符串为二维码；非空为包含国家码的数字号码，调用上游真实配对码入口 |
| `cancelPairing()` | `Promise<NativeAccountSnapshot>` | 终止未完成的关联、清除临时凭据；保留数据库；不等于注销账户 |
| `shutdown()` | `Promise<void>` | 停止任务并释放引擎，允许重复调用；不会删除本地账号 |
| `listAccounts()` | `Promise<string>` | Rust 账号目录 JSON：activeId、accounts（id/phone/linked）、cleanupPending；不含凭据或数据库路径 |
| `addAccount()` | `Promise<NativeAccountSnapshot>` | 保留旧账号，打开独立目录的未关联账号；已有空白关联槽时复用，不伪造新身份 |
| `switchAccount(accountId)` | `Promise<NativeAccountSnapshot>` | 校验已登记的 ID，关闭并等待旧引擎释放后打开目标账号；切换本身不表示已联网 |
| `logoutAccount()` | `Promise<NativeLogoutResult>` | 尝试远端 deregistration，关闭并释放本机引擎、停用目录并清理该账号数据；分别返回 snapshot、remoteConfirmed、localCleanup |

快照字段：`initialized`、`linked`、`connected`、`phase`、`dataDir`、`qrCode`、`pairingCode`、`errorCode`、`generation`。`linked` 表示已有协议关联身份；`connected` 表示当前已通过协议认证的连接。存储打开、WebSocket 建立和二维码显示均不能替代账号认证成功。

二维码和配对码是临时认证信息，只允许在用户正在关联时展示。取消、过期、成功和页面退后台应清除展示，不进入普通日志、错误消息和验收附件。`generation` 防止已取消的旧任务更新新关联状态。

Promise 由 NAPI 的 `Env::spawn_future` 调度；Env、VM 对象和 UI 回调不传入协议异步任务。原生桥按 ArkVM 环境隔离，注册环境清理回调；同一进程只允许一个账户运行时持有协议存储。Ability 销毁还应显式 `shutdown`，清理回调用于兜底中断。

## ABI 6 账号管理

`initialize(dataDir, profile)` 中的 dataDir 现在是账号目录根。首次升级将原根目录中的 protocol.db/app.db 登记为 legacy，在原位置继续使用；新账号使用根目录下 accounts/<随机 ID>。账号目录由 Rust 双槽文件保存，损坏时读取上一次有效记录；两槽均损坏则明确报错，不能清库或假装没有账号。

业务请求在 NAPI 调用时捕获账号 epoch，取得 Engine 前后均核对 epoch，排在账号切换之后的旧请求不能绑定新账号。切换等待旧 Engine、协议后台 owner 和独立设置任务释放账户 lease。界面先卸载旧聊天页，清空资料/头像缓存并停止媒体，取消已发布通知；旧快照不能回写新页面。

退出与关闭区分：shutdown 保留凭据；logout 显式清除当前账号凭据和聊天库。服务端未确认时提示在主手机关联设备中移除；本地清理失败保留停用记录并在下次打开账号管理时重试。两个目录恢复槽均写入停用记录后才清理，退出最后一个账号会打开新的空白账号目录，不能重开已退出的凭据。

手机号流程使用 requesting_code，阶段一的类型化请求错误由直接调用者处理。服务端 400/429 未指定 backoff 时使用 60 秒本地退避，不自动重复取码；UI 保留前台表单号码供更正和明确重试。真实账号取码和两个真实账号的联网切换仍需独立验收。

认证使用易失快照；聊天使用 Rust SQLite 读模型和递增 revision，当前不是持久事件日志或 TSFN 订阅。SQLite 尚未完成静态加密，仅限研发测试账号。

## ABI 5 消息操作

| 导出 | 返回 | 语义 |
| --- | --- | --- |
| `replyText(address,rowId,body,operation)` | Promise<string> | 从 Rust 原始消息读取作者、ID 和引用内容，事务排队文字回复；返回排队记录，不表示送达 |
| `forwardMessage(address,rowId,destination,operation)` | Promise<string> | 从 Rust 原始载荷取正常消息，使用锁定上游 `prepare_for_forward` 清理引用链/源 secret 并标记转发；事务排队新消息，保留相同 operation 的幂等性 |
| `actOnMessage(address,rowId,action,value,operation)` | Promise<string> | action 为 edit/revoke/react；只允许编辑本人文字和撤回本人消息；react 为六种常用 emoji 或空字符串移除；作者与 fromMe 不接受 UI 注入 |
| `refreshMessageRows(address,rowIdsJson)` | Promise<string> | 返回当前账号/会话内仍存在的指定行，最多 20000 行；用于同时刷新已加载的旧页，缺失行从 UI 移除 |
| `listStarredMessages(query,cursor,limit)` | Promise<string> | 当前账号所有本机星标消息的稳定分页，与逐会话查询使用相同消息读模型和 revision |

消息 DTO 新增 `reply`、`reactions`、`edited`、`action`、`actionStatus`。`reply` 只含引用 ID、作者和有界展示摘要；`reactions` 只含回应者与 emoji。原始 protobuf、媒体密钥和消息 secret 保留在 Rust 内，不通过这些字段暴露。

操作账本先持久化 operation 和目标行再发协议请求。`submitted` 是已提交，`acknowledged` 来自匹配会话和外层操作 ID 的服务器 ACK，`failed` 来自服务器拒绝，`rejected` 表示锁定上游可证明尚未发送的类型化拒绝；断网、超时或重启中的未确认操作保留 `unknown`。同一 operation 不重复发送，同一消息上未确认的同类操作不接受换 ID 盲重试。实际本账号同步回显可以将操作归约为 `observed` 或 `superseded`；UI 不把服务器 ACK 描述成对方设备已展示。

ACK 可以先于发送 future 返回：短期有界 ACK 表在两端到达时都执行关联。正文修改/撤回只在匹配的 ACK 或入站已解密控制消息后应用；跨会话 ID、群内其他作者同 ID、旧 edit/reaction 重放不得改错记录。入站控制在 durability hook 放行 transport ACK 之前持久化，先到达的撤回在原消息/历史晚到时仍生效；撤回会清除载荷、缓存字节、星标和未消费通知。清空会话清除相关操作正文与控制载荷，并用既有 cleared keys 阻止晚到事件恢复它们。

当前限制：回复只支持普通消息的文字回复；一次查看、限时消息、受高级聊天隐私限制的转发明确拒绝；投票/活动不能通过普通转发重用源 secret。社区公告群等需要独立原始 creator/secret 的编辑若上游拒绝则明确未发送；群管理员撤回其他作者的接收归约仍需专门核对权限。新 UI 入口不代表真实账号/官方客户端互通已经验证。SQLite 静态加密、通话和后台可靠性不因 ABI 升级而完成。

## ABI 4 真实设备画像

ArkTS 从 `deviceInfo` 读取厂商、认证型号、发行版名称和版本，通过 `initialize` 注入 `wa-engine`。Rust 在每次连接前设置 Noise `ClientPayload.UserAgent` 的 `manufacturer`、`device`、`osVersion` 和 `osBuildNumber`；首次配对时同一系统标签也写入 `DeviceProps.os`。型号优先使用 `productModel`，缺失时依次回退到型号别名、市场名和软件型号；关键字段缺失时初始化返回 `DEVICE_PROFILE_UNAVAILABLE`，不使用模拟机型。

## ABI 3 聊天增量

读模型序列化为 JSON 字符串，ArkTS 仅转换为 `ChatModels.ets` 中显式声明的接口；JSON、消息正文、号码和异常源文本均不得记录日志。分页游标不承担认证用途，限于同一账号/查询条件。

| 导出 | 返回 | 语义 |
| --- | --- | --- |
| `chatRevision()` | `Promise<string>` | Rust 存储 revision；页面仅在变化时刷新 |
| `listChats(query, filter, cursor, limit)` | `Promise<string>` | `ConversationPage`；filter 为 all/unread/group/contacts 或 list:<正整数列表ID>；最多 100 条 |
| `listMessages(address, cursor, limit)` | `Promise<string>` | `MessagePage`；按时间戳及行 ID 稳定分页，页面内升序 |
| `openChat(address)` | `Promise<string>` | 创建/打开本地会话；不发送消息或验证号码注册 |
| `saveDraft(address, body)` | `Promise<void>` | Rust 保存草稿 |
| `markChatRead(address)` | `Promise<void>` | 仅清除本地未读数，不发送服务器已读回执 |
| `sendText(address, body, operation)` | `Promise<string>` | 事务保存消息及稳定操作/消息 ID 后返回本地消息行；不代表已送达 |
| `retryMessage(address, id)` | `Promise<void>` | 对失败/未知的本机发送操作复用消息 ID 重试 |

会话读写校验当前协议账号与 AppStore 所属账号。入站去重键为 `(chat_id, sender, message_id)`；本账号设备回显使用统一 self 作者键。已知 PN/LID 映射使用锁定上游查询接口归一到 PN，不猜测未知映射。映射持久化到 Rust 的 `chat_aliases`：延迟获知映射时在事务中合并已有会话、消息、未读、草稿和列表引用；重复消息合并保留本机发送操作及真实回执。旧地址继续支持读取、草稿、发送、重试、导出和已读操作。`Conversation.aliases`、通知事件的 `aliases` 是逗号分隔的已确认旧地址，供界面快照更新已选会话与抑制正在阅读会话的通知。

联系人命名优先级为已同步的通讯录姓名、历史会话名称、真实 push name；历史流同时读取会话字段及 remainder 中的 pushnames / PN-LID 映射。旧库升级会从既存消息回填姓名，并从原未读计数回填逐消息未读标志；没有真实姓名数据时保留地址，不根据头像或昵称相似度合并。

普通建群的 `contacts` 分页读取当前账号的私聊和已同步姓名的联系人，按协议确认的号码地址去重，并过滤当前账号本人和暂时缺少号码映射的 LID。按姓名或号码搜索，返回项目可用于选择成员。读取通讯录不会创建聊天记录，收到联系人删除事件后保留既有私聊。

通知偏好 v2 默认启用发送者和正文预览，并迁移 v1 的旧默认；后续显式关闭预览仍会隐藏发送者、正文和联系人头像。头像由实际服务器 URL 有界下载、解码为 128×128 PixelMap 后通过系统 `largeIcon` 发布；头像缺失、隐私限制或下载失败不阻止文字通知。真实系统展示效果仍需设备验证。

发送状态为 queued → submitting → submitted → acknowledged → delivered → read，acknowledged 必须来自消息类服务器 ACK，后两者必须来自真实对方回执。错误/超时后的结果为 unknown；进程重启将 submitting/submitted 转为 unknown，不自动重发。群聊回执不代表全员；其他设备同步的本账号消息只显示 synced。


## ABI 3 设置增量

这些均为附加导出，运行 facade 和 `Index.d.ets` 类型 facade 必须与生成声明一致。服务器设置要求已关联、session ready；20 秒请求边界、操作串行、会话 generation 和 client 身份检查。写入成功后的独立读取失败返回 `SETTINGS_SAVED_REFRESH_FAILED` 或 `SETTINGS_SAVE_NOT_CONFIRMED`，不能无提示重发写入。固定上游没有真实能力的设置不合成接口。

| 导出 | 返回 | 语义 |
| --- | --- | --- |
| `getOwnProfile()` | Promise<string> | phone/name/about/username 实际资料 DTO |
| `setProfileName(value)` | Promise<string> | name/syncPending；presence 接受与 app-state 同步分别记录 |
| `syncProfileName(value)` | Promise<void> | 仅重试当前同名 app-state，不重发 presence |
| `setProfileAbout(value)` | Promise<string> | 写后独立读取核对，返回实际资料 |
| `getOwnPhoto()` | Promise<string> | found/absent 状态、实际 picture ID 与服务器 URL；拒绝/不完整不是缺失 |
| `setProfilePhoto(ArrayBuffer)` | Promise<string> | JS 线程复制 JPEG 字节，Rust future 不持有 ArkVM 借用；写后核对服务器 ID |
| `removeProfilePhoto()` | Promise<string> | 显式移除后独立核对 absent |
| `getPrivacySettings()` / `setPrivacySetting(category,value)` | Promise<string> | 真实分类值列表；严格白名单；不伪造联系人排除编辑 |
| `getBlockedContacts()` / `setContactBlocked(address,blocked)` | Promise<string> | 真实地址列表；必要时查询 PN/LID 映射；写后独立确认 |
| `getLinkedDevices()` | Promise<string> | 实际设备 JID 数组；不包含未查询的名称/在线时间，不提供撤销 |
| `getChatLists()` / `getChatListMembers(id)` | Promise<string> | Rust 本机列表/成员引用；内置收藏 ID 1 |
| `saveChatList(id,name,membersJson)` | Promise<string> | 空 ID 新建，否则改名与替换成员；真实会话 FK，整事务回滚；返回 ID |
| `deleteChatList(id)` | Promise<void> | 删除本机列表及成员关系，保留聊天/消息；收藏列表受保护 |
| `getChatStatistics()` | Promise<string> | Rust 消息数/会话数/文本字节/未确认本机发送操作统计 |
| `exportConversation(address)` | Promise<string> | SQLite 一致快照 JSON，不包含 drafts/operationId/协议密钥；最多 20000 条和 8 MiB 原始正文 |
| `getNotificationEvents()` | Promise<string> | 入站事务产生的真实新未读事件，历史/本机发送/重复回放不产生事件；最多 50 条，24 小时/2000 条有界保留 |
| `acknowledgeNotifications(idsJson)` | Promise<void> | 系统 publish 成功后确认；设置/系统权限禁用或会话已打开则有意消费，不在重新启用时重放旧通知 |

本机列表、统计、通知和导出同样核对协议账号与 AppStore owner，可以使用已关联的离线存储。关闭账号或 VM 环境后不访问旧引擎。通知 ID 基于事件 ID，失败不确认，重试使用相同系统 ID；点击通知仅返回 EntryAbility，指定会话路由尚未实现。所有 JSON、号码、服务器 URL 和错误原文均不得写普通日志。

### ABI 7：更新、社群、前台通话

- `getHomeFeed(section,address,cursor,refresh)`、`getHomeEntry(scope,id,parent)` 返回 Rust 持久缓存/当前实体的 JSON；动态有 24 小时期限，频道消息以 `(scope,parent,id)` 隔离不同频道的相同 server ID。实体不存在返回 JSON null，存储错误单独拒绝。列表刷新失败保留真实缓存及 errorCode。
- `findChannel(invite)` 查真实邀请；`searchChannels(query,cursor)` 使用锁定上游的 typed MEX 变量，空查询取服务器推荐、关键词查询支持游标。搜索结果不推断关注身份，打开详情后再读取实际角色。
- `performHomeAction(action,target,body,options,operation)` 包括动态文字发布/删除、频道关注/取消关注/静音/发布/回应/资料管理、社群创建/加入/关联子群/解除关联/介绍/退出/停用。非幂等操作先持久化 unknown；同 operation、同参数只观察原结果，换参数拒绝。submitted、acknowledged、pending_approval、needs_configuration、partial、unknown 分开。
- 普通群聊使用 `performHomeAction('group_create', '', name, options, operation)`，成员通过 `options.recipients` 传入。收到有效群地址后，Rust 将新群写入聊天库。成员名单全部核对成功时返回 `confirmed`。群已创建但成员不全或名单无法核对时返回 `partial` 和群地址。创建结果不明时返回 `unknown`。
- `sendHomeMedia(target,body,options,content,data,operation)` 接收最多 32 MiB 的真实图片/视频；受众需明确选择且匹配已同步的隐私 token。Rust 校验格式和正文、绑定内容摘要、真实上传并发送。`getHomeMedia(scope,id,parent)` 在解密/下载后再次检查账号、原载荷和过期/撤回；不把媒体写普通日志。ArkTS 临时视频文件在离页/后台/到期时释放。
- `markStatusSeen(id)` 保存本地查看状态，并通过上游 privacy-aware receipt 发送实际查看回执。查看者列表只显示收到的 read/played 回执，不把受众名单当作查看者。撤回使用独立 stanza ID，服务器 message ACK 通过该 ID 删除目标及媒体载荷并建立重放墓碑。
- `prepareCall(peer,video,incoming)` 只准备有界媒体端口；平台授权和 AudioKit/CameraKit/AVCodecKit 准备完成后，`startCall(token)` 才实际拨号/接听。`getCallSnapshot()`、`controlCall(token,action)` 查询/拒接/挂断/静音/视频方向；呼叫 ID、relayReady 与媒体计数来自真实调用和媒体队列。
- `pushCallAudio/pullCallAudio`：16 kHz 单声道、S16LE，Rust 聚合为每帧 960 samples；双向队列各最多 8 帧。过期 token 拒绝，不允许旧账号/旧通话数据进入新会话。
- `pushCallVideo/pullCallVideo`：H.264 Annex-B access unit，有界 3 帧。pull 返回 6 字节头（旋转 quarter turns 1 字节、RTP 时间戳 u32 LE、关键帧标记 1 字节）后接 access unit；头不写入媒体文件。
- `openCallVideo/closeCallVideo/readCameraVideo/writeRemoteVideo/requestCameraKeyframe` 管理系统 H.264 编解码器和 surface。编码数据由实际摄像头输入，解码数据来自 Rust VoIP 的实际远端帧；空端口不填假视频。账号切换、环境销毁和关闭均释放资源。
- 当前通话只支持应用前台；离开前台会结束通话，未承诺进程退出后的来电唤醒/后台接收。UI 只有在真实接受、relay 已分配且有输入/输出音频后显示通话中。平台资源分配测试不能代替双向语音/视频互通。
- 原生构建清单记录 Rust/C++/Cargo/工具链配置的 sourceSha256。构建期间源码变化则不 staging；正式 HAP 验证两架构 ABI、revision、源码摘要及 ELF runtime sections，与最终库一致后才交付。
