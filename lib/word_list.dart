// v1.5：每日单词卡自带的词表。高考英语里常考、又容易记不牢的词，按字母排。
// 每行「单词|词性和意思」，词义是自己写的常用义（不是哪本书的原文）。
// 背完这些还想要，可以在单词卡里让 AI 再出一批，或者从 B站 英文视频的字幕里挑生词。
const builtinWords = '''
ability|n. 能力；才能
abroad|adv. 在国外；到国外
absence|n. 缺席；不在
absorb|v. 吸收；使全神贯注
academic|adj. 学术的；学业的
accept|v. 接受；同意
access|n. 通道；使用权 v. 进入；使用
accident|n. 事故；意外
accompany|v. 陪伴；伴随
accomplish|v. 完成；实现
account|n. 账户；描述 v. 解释（for）
accurate|adj. 准确的；精确的
achieve|v. 实现；达到
acquire|v. 获得；学到
active|adj. 积极的；活跃的
adapt|v. 适应；改编
addition|n. 加；增加的东西（in addition 另外）
adjust|v. 调整；适应
admire|v. 钦佩；欣赏
admit|v. 承认；准许进入
adopt|v. 采用；收养
advance|v. 前进；进步 n. 进展（in advance 提前）
advantage|n. 优点；好处
adventure|n. 冒险；奇遇
advertise|v. 做广告；宣传
affect|v. 影响
afford|v. 买得起；负担得起
agriculture|n. 农业
aim|n. 目标 v. 瞄准；旨在
alarm|n. 警报；闹钟 v. 使惊恐
alternative|n. 可供选择的事物 adj. 替代的
amazing|adj. 令人惊奇的
ambition|n. 雄心；抱负
amount|n. 数量；总额
amuse|v. 逗乐；使发笑
ancient|adj. 古代的；古老的
announce|v. 宣布；通告
annual|adj. 每年的；年度的
anxious|adj. 焦虑的；渴望的
apologize|v. 道歉
apparent|adj. 明显的；表面上的
appeal|v. 呼吁；吸引 n. 吸引力
appear|v. 出现；似乎
apply|v. 申请；应用
appointment|n. 约会；预约；任命
appreciate|v. 欣赏；感激
approach|n. 方法 v. 接近；靠近
appropriate|adj. 合适的；恰当的
approve|v. 批准；赞成
argue|v. 争论；主张
arrange|v. 安排；整理
arrest|v. 逮捕 n. 逮捕
article|n. 文章；物品
ashamed|adj. 羞愧的
aspect|n. 方面
assess|v. 评估；评价
assist|v. 帮助；协助
associate|v. 联想；联系
assume|v. 假定；承担
atmosphere|n. 大气；气氛
attach|v. 附上；连接
attempt|n. 尝试 v. 试图
attend|v. 出席；参加；照料
attitude|n. 态度
attract|v. 吸引
audience|n. 观众；听众
author|n. 作者
available|adj. 可获得的；有空的
average|adj. 平均的；普通的 n. 平均数
avoid|v. 避免
award|n. 奖 v. 授予
aware|adj. 意识到的；知道的
awkward|adj. 尴尬的；笨拙的
balance|n. 平衡 v. 使平衡
barrier|n. 障碍；屏障
basis|n. 基础；根据
behave|v. 表现；举止端正
belief|n. 信念；信仰
belong|v. 属于（to）
benefit|n. 好处 v. 有益于；受益
bother|v. 打扰；烦恼
brave|adj. 勇敢的
breath|n. 呼吸；气息
brief|adj. 简短的
brilliant|adj. 杰出的；明亮的
budget|n. 预算
burden|n. 负担
calm|adj. 平静的 v. 使平静
campaign|n. 运动；活动
cancel|v. 取消
capable|adj. 有能力的（of）
career|n. 职业；生涯
casual|adj. 随便的；休闲的
celebrate|v. 庆祝
challenge|n. 挑战 v. 向……挑战
championship|n. 锦标赛；冠军
character|n. 性格；角色；汉字
charge|v. 收费；充电；指控 n. 费用（in charge of 负责）
charity|n. 慈善；慈善机构
chemical|adj. 化学的 n. 化学品
circumstance|n. 情况；环境
citizen|n. 公民；市民
claim|v. 声称；认领 n. 要求
classic|adj. 经典的 n. 经典作品
climate|n. 气候
collapse|v. 倒塌；崩溃
colleague|n. 同事
combine|v. 结合；联合
comfort|n. 舒适；安慰 v. 安慰
comment|n. 评论 v. 发表评论
commit|v. 犯（错）；承诺；致力于
communicate|v. 交流；沟通
community|n. 社区；群体
companion|n. 同伴；伙伴
compare|v. 比较；比作
compete|v. 竞争；比赛
complain|v. 抱怨；投诉
complex|adj. 复杂的
concentrate|v. 集中注意力（on）
concern|n. 担心；关心的事 v. 涉及；使担心
conclude|v. 得出结论；结束
condition|n. 条件；状况
conduct|v. 实施；指挥 n. 行为
confident|adj. 自信的；确信的
confirm|v. 确认；证实
conflict|n. 冲突；矛盾
confuse|v. 使困惑；混淆
connect|v. 连接；联系
conscious|adj. 有意识的；神志清醒的
consequence|n. 结果；后果
consider|v. 考虑；认为
consist|v. 由……组成（of）
constant|adj. 不断的；恒定的
construct|v. 建造；构造
consume|v. 消耗；消费
contact|n. 联系 v. 联系
contain|v. 包含；容纳
content|n. 内容 adj. 满足的
contribute|v. 贡献；捐献；促成（to）
convenient|adj. 方便的
convince|v. 说服；使确信
cooperate|v. 合作
cope|v. 应付；处理（with）
courage|n. 勇气
crash|v. 碰撞；坠毁 n. 撞车
creative|adj. 有创造力的
creature|n. 生物；动物
crisis|n. 危机
criticize|v. 批评
crowd|n. 人群 v. 挤满
curious|adj. 好奇的
current|adj. 当前的 n. 水流；电流
custom|n. 习俗；风俗
damage|n. 损害 v. 损坏
debate|n. 辩论 v. 辩论
decade|n. 十年
decline|v. 下降；拒绝 n. 下降
decrease|v. 减少 n. 减少
defeat|v. 打败 n. 失败
defend|v. 保卫；辩护
definitely|adv. 肯定地；明确地
degree|n. 程度；度数；学位
delay|v. 推迟；耽搁 n. 延误
deliver|v. 递送；发表（演讲）
demand|n. 需求；要求 v. 要求
deny|v. 否认；拒绝
depend|v. 依靠；取决于（on）
deserve|v. 应得；值得
desire|n. 渴望 v. 渴望
despite|prep. 尽管
destroy|v. 毁坏；破坏
detail|n. 细节
determine|v. 决定；下定决心
device|n. 装置；设备
devote|v. 致力于；献身（to）
digital|adj. 数字的；数码的
disappoint|v. 使失望
disaster|n. 灾难
discount|n. 折扣
discover|v. 发现
disease|n. 疾病
display|v. 展示；陈列 n. 展览
distance|n. 距离
disturb|v. 打扰；扰乱
divide|v. 分开；划分
donate|v. 捐赠
doubt|n. 怀疑 v. 怀疑
dramatic|adj. 戏剧性的；巨大的
due|adj. 预期的；应到的（due to 由于）
effect|n. 影响；效果
efficient|adj. 有效率的
effort|n. 努力
elderly|adj. 年长的 n. 老人们
eliminate|v. 消除；淘汰
embarrass|v. 使尴尬
emergency|n. 紧急情况
emotion|n. 情感；情绪
emphasis|n. 强调；重点
encourage|v. 鼓励
energetic|adj. 精力充沛的
engage|v. 参与；吸引
enormous|adj. 巨大的
ensure|v. 确保
environment|n. 环境
equal|adj. 平等的；相等的
equipment|n. 设备；装备
escape|v. 逃脱 n. 逃跑
essential|adj. 必要的；本质的
establish|v. 建立；创立
estimate|v. 估计 n. 估计
evaluate|v. 评价；评估
event|n. 事件；比赛项目
evidence|n. 证据
evolve|v. 进化；发展
exactly|adv. 精确地；正是
examine|v. 检查；考查
exchange|v. 交换 n. 交流
exhausted|adj. 精疲力竭的
exhibition|n. 展览
exist|v. 存在
expand|v. 扩大；扩张
expect|v. 期待；预料
expense|n. 费用；开支
experiment|n. 实验
expert|n. 专家
explore|v. 探索；探究
expose|v. 暴露；使接触
express|v. 表达 adj. 快速的
extend|v. 延伸；扩展
extra|adj. 额外的
extraordinary|adj. 非凡的；特别的
extreme|adj. 极端的
facility|n. 设施；设备
factor|n. 因素
failure|n. 失败
faith|n. 信心；信仰
familiar|adj. 熟悉的（with）
fantastic|adj. 极好的
fascinating|adj. 迷人的；吸引人的
feature|n. 特征 v. 以……为特色
figure|n. 数字；人物；身材 v. 认为（figure out 弄明白）
financial|adj. 财政的；金融的
flexible|adj. 灵活的；可弯曲的
focus|v. 集中（on） n. 焦点
forecast|n. 预报 v. 预测
fortune|n. 运气；财富
found|v. 建立；创办（find 的过去式也是 found）
frequent|adj. 频繁的
frustrate|v. 使沮丧；挫败
function|n. 功能 v. 运转
fundamental|adj. 基本的；根本的
generate|v. 产生；发电
generous|adj. 慷慨的；大方的
gentle|adj. 温柔的；温和的
genuine|adj. 真正的；真诚的
global|adj. 全球的
goal|n. 目标；球门
graduate|v. 毕业 n. 毕业生
grateful|adj. 感激的
guarantee|v. 保证 n. 保证
guilty|adj. 内疚的；有罪的
habit|n. 习惯
handle|v. 处理 n. 把手
harmony|n. 和谐
hesitate|v. 犹豫
highlight|v. 强调 n. 最精彩的部分
honest|adj. 诚实的
honor|n. 荣誉 v. 尊敬
host|v. 主办；主持 n. 主人
identify|v. 识别；确认
ignore|v. 忽视；不理睬
illustrate|v. 说明；给……加插图
imagine|v. 想象
immediately|adv. 立即
impact|n. 影响；冲击
impress|v. 给……留下深刻印象
improve|v. 改善；提高
include|v. 包括
income|n. 收入
increase|v. 增加 n. 增加
independent|adj. 独立的
indicate|v. 表明；指示
individual|adj. 个人的 n. 个人
influence|n. 影响 v. 影响
inform|v. 通知；告诉
initial|adj. 最初的
injure|v. 伤害；使受伤
innocent|adj. 无辜的；天真的
insist|v. 坚持（on）
inspire|v. 激励；启发
instead|adv. 代替；反而
instruct|v. 指导；命令
intelligent|adj. 聪明的；智能的
intend|v. 打算
interact|v. 互动；相互作用
interrupt|v. 打断
introduce|v. 介绍；引进
invent|v. 发明
invest|v. 投资
investigate|v. 调查
involve|v. 涉及；使参与
issue|n. 问题；议题 v. 发布
journey|n. 旅程
judge|v. 判断 n. 法官；裁判
justify|v. 证明……正当
knowledge|n. 知识
labor|n. 劳动；劳工
lack|n. 缺乏 v. 缺少
landscape|n. 风景；景观
launch|v. 发射；发起 n. 发布
lecture|n. 讲座
limit|n. 限制 v. 限制
literature|n. 文学
local|adj. 当地的
locate|v. 位于；找到
logical|adj. 合乎逻辑的
loose|adj. 松的；宽松的
maintain|v. 保持；维修
major|adj. 主要的 n. 专业 v. 主修（in）
manage|v. 设法做到；管理
manner|n. 方式；（复数）礼貌
material|n. 材料
measure|v. 测量 n. 措施
medal|n. 奖牌
mental|adj. 精神的；心理的
mention|v. 提到
method|n. 方法
minor|adj. 较小的；次要的
mission|n. 任务；使命
mood|n. 心情
motivate|v. 激励；激发
mysterious|adj. 神秘的
native|adj. 本地的；母语的
nature|n. 自然；本性
necessary|adj. 必要的
negative|adj. 消极的；否定的
nervous|adj. 紧张的
neutral|adj. 中立的
notice|v. 注意到 n. 通知
obey|v. 服从；遵守
object|n. 物体；目标 v. 反对（to）
observe|v. 观察；遵守
obtain|v. 获得
obvious|adj. 明显的
occasion|n. 场合；时机
occupy|v. 占据；使忙碌
occur|v. 发生；（想法）出现（to）
offer|v. 提供；主动提出 n. 提议
operate|v. 操作；动手术
opinion|n. 观点；意见
opportunity|n. 机会
oppose|v. 反对
optimistic|adj. 乐观的
ordinary|adj. 普通的
organize|v. 组织
original|adj. 原来的；原创的
outstanding|adj. 杰出的；显著的
overcome|v. 克服
participate|v. 参加（in）
particular|adj. 特别的；特定的
passion|n. 热情；激情
patient|adj. 耐心的 n. 病人
perform|v. 表演；执行
permit|v. 允许 n. 许可证
persuade|v. 说服
phenomenon|n. 现象
physical|adj. 身体的；物理的
pollution|n. 污染
popular|adj. 受欢迎的；流行的
positive|adj. 积极的；肯定的
possess|v. 拥有
potential|adj. 潜在的 n. 潜力
precious|adj. 珍贵的
predict|v. 预测
prefer|v. 更喜欢
prepare|v. 准备
present|adj. 现在的；出席的 n. 礼物 v. 呈现
pressure|n. 压力
prevent|v. 阻止；预防（from）
previous|adj. 以前的
principle|n. 原则；原理
priority|n. 优先；优先事项
process|n. 过程 v. 处理
produce|v. 生产；产生
professional|adj. 专业的；职业的
progress|n. 进步；进展
promote|v. 促进；提升；推销
proper|adj. 适当的
protect|v. 保护
prove|v. 证明；结果是
provide|v. 提供
publish|v. 出版；发表
purchase|v. 购买 n. 购买
pursue|v. 追求；继续
quality|n. 质量；品质
quantity|n. 数量
range|n. 范围 v. 在……范围内变化
rare|adj. 稀有的；罕见的
react|v. 反应
reality|n. 现实
realize|v. 意识到；实现
reasonable|adj. 合理的
receive|v. 收到
recognize|v. 认出；承认
recommend|v. 推荐；建议
recover|v. 恢复；康复
reduce|v. 减少
reflect|v. 反映；反思
refuse|v. 拒绝
regard|v. 把……看作（as）
region|n. 地区
regret|v. 后悔 n. 遗憾
regular|adj. 规律的；定期的
reject|v. 拒绝；排斥
relate|v. 联系；有关（to）
relax|v. 放松
release|v. 释放；发布
relevant|adj. 相关的
reliable|adj. 可靠的
relief|n. 宽慰；减轻
rely|v. 依靠（on）
remain|v. 保持；剩下
remarkable|adj. 非凡的；值得注意的
remind|v. 提醒（of）
remove|v. 移除；去掉
replace|v. 代替；替换
represent|v. 代表；表现
reputation|n. 名声
request|n. 请求 v. 请求
require|v. 需要；要求
rescue|v. 营救 n. 营救
research|n. 研究 v. 研究
reserve|v. 预订；保留
resist|v. 抵抗；忍住
resource|n. 资源
respect|n. 尊重 v. 尊重
respond|v. 回应；作出反应
responsible|adj. 负责的（for）
restore|v. 恢复；修复
result|n. 结果 v. 导致（in）；起因于（from）
reveal|v. 揭示；显示
reward|n. 奖励 v. 奖励
risk|n. 风险 v. 冒险
role|n. 角色；作用
routine|n. 常规；日常
satisfy|v. 使满意
scenery|n. 风景
schedule|n. 日程表 v. 安排
scholarship|n. 奖学金
security|n. 安全；保障
seek|v. 寻找；寻求
select|v. 挑选
sensitive|adj. 敏感的
serious|adj. 严重的；严肃的
settle|v. 定居；解决
severe|adj. 严重的；严厉的
shelter|n. 庇护所 v. 保护
significant|adj. 重要的；显著的
similar|adj. 相似的（to）
situation|n. 情况
skill|n. 技能
society|n. 社会
solution|n. 解决办法
source|n. 来源
species|n. 物种
specific|adj. 具体的；特定的
stable|adj. 稳定的
status|n. 地位；状态
strategy|n. 策略
strength|n. 力量；长处
stress|n. 压力；强调 v. 强调
struggle|v. 奋斗；挣扎 n. 斗争
submit|v. 提交；服从
succeed|v. 成功（in）
sufficient|adj. 足够的
suggest|v. 建议；表明
suitable|adj. 合适的（for）
supply|n. 供应 v. 提供
support|v. 支持 n. 支持
suppose|v. 假设；认为（be supposed to 应该）
surround|v. 包围；环绕
survey|n. 调查 v. 调查
survive|v. 幸存；存活
suspect|v. 怀疑 n. 嫌疑人
sustain|v. 维持；支撑
symbol|n. 象征；符号
sympathy|n. 同情
talent|n. 天赋；人才
target|n. 目标 v. 把……作为目标
technique|n. 技术；技巧
temporary|adj. 暂时的
tend|v. 倾向于；照料
tension|n. 紧张
theory|n. 理论
threat|n. 威胁
tolerate|v. 容忍
tough|adj. 艰难的；坚强的
tradition|n. 传统
transform|v. 改变；转变
transport|n. 运输 v. 运输
treat|v. 对待；治疗；请客 n. 款待
tremendous|adj. 巨大的
trend|n. 趋势
typical|adj. 典型的
unique|adj. 独特的
universe|n. 宇宙
urgent|adj. 紧急的
valuable|adj. 有价值的；贵重的
vary|v. 变化；不同
victim|n. 受害者
victory|n. 胜利
violent|adj. 暴力的；猛烈的
vision|n. 视力；远见
vital|adj. 极其重要的
volunteer|n. 志愿者 v. 自愿做
wealth|n. 财富
welfare|n. 福利；幸福
wisdom|n. 智慧
withdraw|v. 撤回；取（钱）
witness|v. 目睹 n. 目击者
worth|adj. 值得的 n. 价值
''';
