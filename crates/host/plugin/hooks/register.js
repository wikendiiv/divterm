// 会話の番号と、開き直せるか、作業中・待っている・終わったことを、この Mac の中の DivTerm に知らせる。
// 会話の中身（発言と、道具の名前・入力・結果）は、利用者が設定に `claude-plugin = true` と `claude-chat = true` の
// 両方を書いたときだけ、読んで送る。そのときは、頼まれた文を `claude` に渡し、頼まれた回を止め、許可・質問・計画に、
// 利用者の代わりに DivTerm から届いた答えを返すこともする。
// 契約の使用量は、`claude-usage = true` も書いたときだけ、割合と戻る時刻だけを読んで送る。
// `claude` を待たせるのは、その答えを待つ間だけ。

const FIRST_WAIT = 1000
const LONGEST_WAIT = 30000

// 切れ端は毎秒 50 ほど来る。1 つずつ送ると、中身より包みが大きい
const CHAT_PAUSE = 50
const CHAT_RETRY = 1000
// 止めた回の、行にならなかった文を消すまで。行は、回の終わりの知らせより遅れることがある
const LEFTOVER_WAIT = 1000
// スマホで数十画面分
const ROWS = 200
const LONGEST_TEXT = 60000
const LONGEST_TOOL = 10000
// 付けないと、途中で切れたファイルの名前が、別の名前に見える
const CUT_HERE = '..（途中まで）'
// 1 行が 1 MiB を超えると、つながりごと切られる。日本語は、1 字が 3 バイトになる
const LONGEST_LINE = 300000

// 待っている文は、途中の文が変わるたびに送り直される
const SAY_HEAD = 2000
const REASON_HEAD = 500
const MOST_SAYS = 40
// ふつうは 20 ミリ秒ほどで返る。渡すのと同時に確認などが開くと、閉じるまで返らない
const HAND_WAIT = 1000
// ほかのモードでは、許可の判定が、送った文を本人の言葉として読むか、確かめていない
const OPEN_MODES = ['default', 'acceptEdits', 'auto', 'dontAsk', 'bypassPermissions']
const STOPPED = ['the session was stopped', 'was removed from the queue']

// 1 行に収める。切って見せると、見えていない所を許させることになるので、長いものは出さない
const LONGEST_ASK = 40000
const MOST_ASKS = 4
const HEARD_WAIT = 1000
const KINDS = new Map([['AskUserQuestion', 'question'], ['ExitPlanMode', 'plan']])
const ASKING = ['permission prompt', 'input needed']
// 裏の頼みを放してから確認が出るまでは、0.3 秒ほどかかる
const SHOWN_WITH = 100

// 契約にあるもの。ほかの種類や費用は、読んでも送らない
const WINDOWS = ['five_hour', 'seven_day']
// 長い回の間は、数字が動かないと知らせが来ない。確かめ続けているのに、古く見える
const USAGE_PAUSE = 60000

let token = null
let isAllowed = false
let session = null
let isSaved = false
let state = null
let isRunning = false
let last = null

let mayChat = false
// つなぎ直している間も、書いている途中の文に穴を開けないよう、続けて控える
let keepsChat = false
let step = 0
let parts = []
let stepMarks = []
let overAt = null
let tail = null
let toldNow = null
// 見る相手が、どの会話のどの回を見て頼んだかの印。`claude` の番号は外に出さない
let talk = newTalk()
// `undefined` は、まだ分からない。回の途中で読み込み直されると、その回の始まりは知らされない
let turn
let turns = 0
// `claude` に渡すと取り消せないので、手が空くまで、ここで持つ
let says = []
let past = []
const helpers = new Set()
let isStale = false
let needsAll = false
let isSettling = false
let isDue = false
let rouse = () => {}
let giveUp = () => {}

let mayAsk = false
let asks = []
let isUntold = false
let nudge = () => {}
let sends = 0
const heard = new Map()

let mayMeasure = false
// `claude` が持っている数字は、最後の返事が言っていたもの。分からない間は、古いかもしれないので送らない
let repliedAt = null
let measuredAt = 0
let isMeasuring = false
let isMeasureDue = false

// 送れなかった知らせは捨てる。次につながったときの `hello` で、今の様子に追いつく
async function send($, op, args, id = 0) {
  if (token === null) return false
  try {
    await $.process.send({ token, text: JSON.stringify({ id, op, args }) + '\n' })
    return true
  } catch {
    return false
  }
}

// 切れた相手への送信は、終わらないことがある
function sendChat($, message) {
  return new Promise(done => {
    giveUp = () => done(false)
    void send($, 'agent.chat', message).then(done)
  })
}

function tell($, news) {
  if (isAllowed) void send($, 'agent.tell', news)
}

// 状態は変わったときにしか届かない。つながるたびに、今の様子を送る
async function hello($) {
  const peer = token
  const id = session === null ? await $.session.id() : null
  const read = state === null ? (await $.session.info()).state : undefined
  // 読んでいる間に知らせが来ていたら、そちらのほうが新しい
  if (session === null) session = id
  if (state === null) state = { status: read?.status ?? 'idle', waitingFor: read?.waitingFor ?? null }
  // 読んでいる間に相手が替わっていたら、新しい相手は、まだ「よい」と言っていない
  if (token !== peer) return
  // ここから送り始めるまで待たない。待つと、その間の知らせが先に出て、中身が古くなる
  isAllowed = true
  tell($, { type: 'hello', session, isSaved, state, isRunning, last, chat: 1 })
  void save($)
}

// 何も話していない会話は、開き直せない。記録のファイルは、最初の発言でできる
async function save($) {
  const id = session
  if (isSaved || !isAllowed) return
  try {
    const { transcriptPath } = await $.session.info()
    if (!transcriptPath || !(await $.fs.exists(transcriptPath))) return
  } catch {
    return
  }
  // 見ている間に会話が入れ替わっていたら、前の会話のこと
  if (session !== id || isSaved) return
  isSaved = true
  tell($, { type: 'saved', session })
}

function newTalk() {
  return Math.random().toString(36).slice(2, 10)
}

// 回の途中で読み込み直されると、`turn.start` は来ない
function enter(id) {
  if (turn?.id !== id) turn = { number: ++turns, id }
}

function wake() {
  if (!mayChat) return
  isDue = true
  rouse()
}

function readAll() {
  isStale = needsAll = true
  wake()
}

function readNew() {
  // 要約のすぐ後は、まだ前の行が返ることがある
  if (isSettling) needsAll = true
  isSettling = false
  isStale = true
  wake()
}

function lose(say, why, reason) {
  Object.assign(say, { state: 'dropped', why, reason })
  wake()
}

function forget() {
  parts = []
  stepMarks = []
  // 書いている途中で忘れると、続きの切れ端だけが、頭の欠けた文になる
  step++
}

function setChat(isOn) {
  mayChat = keepsChat = isOn
  if (isOn) return readAll()
  forget()
  says = says.filter(say => say.state === 'handed')
}

function begin() {
  stepMarks = []
  overAt = null
  readNew()
  return ++step
}

function take(mine, piece) {
  if (mine !== step) return
  if (piece.kind === 'stop') return finish(mine)
  if (!['text', 'tool', 'thinking'].includes(piece.kind)) return
  // 応答がやり直されると、番号が頭に戻る
  if (parts.some(part => part.step === mine && part.index > piece.index)) {
    parts = parts.filter(part => part.step !== mine || part.index < piece.index)
  }
  let part = parts.find(part => part.step === mine && part.index === piece.index)
  if (part === undefined) {
    finish(mine)
    part = { step: mine, index: piece.index, kind: piece.kind, id: piece.id, name: piece.name, text: '', isDone: false }
    parts.push(part)
  }
  if (piece.kind === 'text') part.text += piece.text
  wake()
}

function finish(mine) {
  for (const part of parts) if (part.step === mine) part.isDone = true
}

// 半分になった絵文字が残っていると、サーバーは 1 通を丸ごと読めない
function clean(text) {
  return text.replace(/[\ud800-\udfff]/gu, '\ufffd')
}

function cut(key, text, limit) {
  if (text.length <= limit) return { [key]: clean(text) }
  return { [key]: clean(text.slice(0, limit)), size: text.length }
}

// 途中で切った JSON は、見る相手が読めない。閉じた形のまま、値の終わりを落とす
function inputOf(given) {
  const whole = JSON.stringify(given) ?? ''
  for (let most = LONGEST_TOOL; most > 0; most >>= 1) {
    let isCut = false
    const input = JSON.stringify(given, (_, value) => {
      if (typeof value !== 'string') return value
      if (value.length <= most) return clean(value)
      isCut = true
      return clean(value.slice(0, most)) + CUT_HERE
    }) ?? ''
    if (input.length <= LONGEST_TOOL) return isCut ? { input, size: whole.length } : { input }
  }
  return cut('input', whole, LONGEST_TOOL)
}

function itemsOf({ role, text, toolUses, toolResults }) {
  const items = (toolResults ?? []).map(result =>
    ({ role, kind: 'result', id: result.tool_use_id, ...cut('text', result.text, LONGEST_TOOL), isError: result.isError }))
  if (text !== '') items.push({ role, kind: 'text', ...cut('text', text, LONGEST_TEXT) })
  for (const use of toolUses) {
    items.push({ role, kind: 'tool', id: use.tool_use_id, name: clean(use.tool), ...inputOf(use.input) })
  }
  return items
}

function marksOf(rows) {
  const own = rows.filter(row => row.role === 'assistant')
  return own.flatMap(row => [`text ${row.text}`, ...row.toolUses.map(use => `tool ${use.tool_use_id}`)])
}

// 前にも同じ短い返事があるかもしれないので、比べるのは、最後の利用者の文より後ろだけ
function newest(rows) {
  let from = rows.length
  while (from > 0 && !(rows[from - 1].role === 'user' && rows[from - 1].text !== '')) from--
  return rows.slice(from)
}

function markOf(part) {
  return part.kind === 'tool' ? `tool ${part.id}` : `text ${part.text}`
}

// 行は、書き終わりの印より先に入ることがある。まだ続くかもしれない文は、外さずに隠す。外すと、続きの頭が欠ける
function live(marks) {
  const shown = parts.filter((part, i) => {
    if (part.kind === 'thinking') return i === parts.length - 1
    return (part.kind === 'tool' || part.text !== '') && !marks.includes(markOf(part))
  })
  return shown.map(({ kind, id, name, text }) => {
    if (kind === 'text') return { kind, ...cut('text', text, LONGEST_TEXT) }
    return kind === 'tool' ? { kind, id, name: clean(name) } : { kind }
  })
}

function saysNow() {
  // 確認や設定の画面が PC で開いている間は、作業中でないのに待つ
  const held = state?.status === 'waiting' ? 'screen' : undefined
  return says.map(({ id, text, state, why = state === 'waiting' ? held : undefined, reason }) =>
    ({ kind: 'say', id, ...cut('text', text, SAY_HEAD), state, why, reason }))
}

function drop(isOld, marks) {
  let count = 0
  parts.forEach((part, i) => {
    const isWritten = part.kind !== 'thinking' && part.isDone && marks.includes(markOf(part))
    if (isOld(part) || isWritten) count = i + 1
  })
  parts = parts.slice(count)
}

function grouped(items, room) {
  const groups = [[]]
  let length = 0
  for (const item of items) {
    const size = JSON.stringify(item).length
    if (length > 0 && length + size > room) {
      groups.push([])
      length = 0
    }
    groups.at(-1).push(item)
    length += size
  }
  return groups
}

// 行と、残った途中の部分を、1 通で送る。別々に送ると、2 重に出る瞬間か、消える瞬間ができる。読み直しが要れば false
async function deliver($) {
  const peer = token
  const stepThen = step
  const overThen = overAt
  const isOver = overAt !== null && Date.now() >= overAt + LEFTOVER_WAIT
  const isReading = isStale
  const isWhole = isReading && (needsAll || tail === null)
  isStale = needsAll = false
  // 読んでいる間に次の一区切りが始まると、控えは空になる
  const known = stepMarks
  // 読んだ後に見ると、行がまだないのに、待っている文だけが消える
  const words = saysNow()
  const about = { talk, turn: turn?.number ?? null, past }
  let rows = []
  let marks = known
  if (isReading) {
    rows = await $.session.messages(isWhole ? { last: ROWS } : { after: tail })
    if (!Array.isArray(rows)) {
      // 要約や巻き戻しで、前に読んだ行がなくなっている
      if (!isWhole) readAll()
      return !isWhole
    }
    // 読んでいる間に、会話か相手が替わっていた。続きは、もう頼んである
    if (needsAll || token !== peer || !mayChat) return true
    marks = isWhole ? marksOf(newest(rows)) : [...known, ...marksOf(rows)]
    // 次の一区切りが始まっていれば、前の一区切りは、もう行になっている
    drop(part => part.step < stepThen || (isOver && part.step === stepThen), marks)
    if (stepThen === step) {
      stepMarks = marks
      if (isOver && overAt === overThen) overAt = null
    } else {
      // 新しい一区切りの行が、もう混ざっていることがある。もう 1 度は読まない
      stepMarks.push(...marksOf(rows))
    }
  }
  const items = rows.flatMap(itemsOf)
  const newTail = rows.at(-1)?.uuid ?? (isWhole ? null : tail)
  const rest = [...live(marks), ...words]
  const text = JSON.stringify([rest, about])
  if (isWhole || items.length > 0 || text !== toldNow) {
    const groups = grouped(items, LONGEST_LINE - text.length)
    for (const [part, group] of groups.entries()) {
      if (token !== peer || !mayChat) return true
      const isLast = part === groups.length - 1
      const message = { part, isLast, isWhole, isCut: isWhole && rows.length >= ROWS, items: group, live: isLast ? rest : [], ...about }
      if (!(await sendChat($, message))) return token !== peer
    }
    toldNow = text
  }
  tail = newTail
  return true
}

function news($) {
  const waits = [new Promise(done => { rouse = done })]
  if (isDue) return
  // 最後の行は、回の終わりの知らせより遅れることがある
  if (mayChat && overAt !== null) {
    waits.push($.clock.sleep(Math.max(0, overAt + LEFTOVER_WAIT - Date.now())))
  }
  return Promise.race(waits)
}

// 読むのも送るのも、ここだけがする。同時に読むと同じ行を 2 度送り、待たずに送ると、状態の知らせを押し出す
async function relay($) {
  for (;;) {
    await news($)
    if (!isDue) isStale = true
    isDue = false
    let isFine = !mayChat
    try {
      // 読むのを待つと、その分だけ遅く入る
      if (mayChat) await hand($)
      isFine ||= await deliver($)
    } catch {}
    if (!isFine) readAll()
    await $.clock.sleep(isFine ? CHAT_PAUSE : CHAT_RETRY)
  }
}

// 読み込み直しや、別の画面での取り消しの後に、同じ印の文をもう 1 度入れない
function settle($, id, how) {
  past = past.filter(done => done.id !== id)
  if (how !== undefined) past = [{ id, how }, ...past].slice(0, MOST_SAYS)
  void keep($)
}

// 古い版の `claude` には `$.state` がなく、呼ぶだけで投げる
async function keep($) {
  try {
    await $.state.set({ plugin: 'divterm', key: 'past' }, past)
  } catch {}
}

async function recall($) {
  try {
    return (await $.state.get({ plugin: 'divterm', key: 'past' })).value ?? []
  } catch {
    return []
  }
}

async function keepReply($) {
  try {
    await $.state.set({ plugin: 'divterm', key: 'replied' }, repliedAt)
  } catch {}
}

async function recallReply($) {
  try {
    return (await $.state.get({ plugin: 'divterm', key: 'replied' })).value ?? null
  } catch {
    return null
  }
}

function usageOf(limits) {
  const known = limits.filter(({ kind }) => WINDOWS.includes(kind)).map(({ kind, percentUsed, resetsAt }) => {
    const resets = Date.parse(resetsAt)
    // 切り上げると、上限に当たっていないのに 100% になる
    const used = Math.min(Math.floor(percentUsed), 100)
    return [kind, resets > 0 ? { used, resets } : { used }]
  })
  return known.length > 0 ? Object.fromEntries(known) : undefined
}

// 重ねて読むと、先に読んだ古い数字が、後から届くことがある
async function measure($) {
  isMeasureDue = true
  if (isMeasuring) return
  isMeasuring = true
  while (isMeasureDue && mayMeasure && repliedAt !== null) {
    isMeasureDue = false
    const peer = token
    // 読んだ後に見ると、読む間に来た返事の時刻が、前の数字に付く
    const at = repliedAt
    try {
      const usage = usageOf((await $.session.usage()).rateLimits)
      if (usage === undefined || token !== peer || !mayMeasure) continue
      measuredAt = at
      void send($, 'agent.usage', { at, ...usage })
    } catch {}
  }
  isMeasuring = false
}

function replied($, response) {
  // 返事が来ないまま終わると、数字は前のまま
  if ((response?.stopReason ?? null) === null) return
  repliedAt = Date.now()
  void keepReply($)
  if (repliedAt - measuredAt >= USAGE_PAUSE) void measure($)
}

function line(say, where) {
  says = [...says.filter(each => each !== say), say]
  // 頼まれてから届くまでに、会話が替わっていることがある
  if (where !== talk) return lose(say, 'moved')
  Object.assign(say, { state: 'waiting', why: undefined, reason: undefined })
  wake()
}

function say({ talk: where, id, text }) {
  if (!mayChat || says.length >= MOST_SAYS || [...past, ...says].some(known => known.id === id)) return
  line({ id, text }, where)
}

function retry({ talk: where, id }) {
  const say = says.find(say => say.id === id && say.state === 'dropped')
  if (say !== undefined) line(say, where)
}

function cancel($, { id }) {
  if (!says.some(say => say.id === id && say.state !== 'handed')) return
  says = says.filter(say => say.id !== id)
  settle($, id, 'forgotten')
  wake()
}

async function submit($, say) {
  try {
    const { drop } = await $.prompt.submit({ text: say.text, asUser: true })
    return drop ?? null
  } catch (error) {
    return String(error?.message ?? error)
  }
}

async function enters($, say) {
  const refusal = await submit($, say)
  settle($, say.id, refusal === null ? 'said' : undefined)
  // 設定を切った後まで、文を持たない
  if (refusal === null || !keepsChat) says = says.filter(each => each !== say)
  else if (STOPPED.some(part => refusal.includes(part))) lose(say, 'stopped')
  // 理由には、送った文が丸ごと入ることもありうる。長い 1 行は、つながりごと切られる
  else lose(say, 'refused', clean(refusal.slice(0, REASON_HEAD)))
  readNew()
}

async function modeOf($) {
  try {
    return (await $.state.get({ plugin: 'engine', key: 'mode' })).value
  } catch {
    return undefined
  }
}

function isFree() {
  // 裏のサブエージェントだけが動く間も `busy` になるが、文は、PC で打ったときと同じに、すぐ入る
  return state?.status === 'idle' || (state?.status === 'busy' && turn === null && helpers.size > 0)
}

async function hand($) {
  const next = says.find(say => say.state === 'waiting')
  if (next === undefined || says.some(say => say.state === 'handed') || !isFree()) return
  // 答えが来なければ、通さない。待ち続けると、会話も届かなくなる
  const isOpen = OPEN_MODES.includes(await Promise.race([modeOf($), $.clock.sleep(HAND_WAIT)]))
  // 読んでいる間に、取り消し・会話の入れ替わり・次の回がありうる
  if (!mayChat || !says.includes(next) || next.state !== 'waiting' || !isFree()) return
  if (!isOpen) return lose(next, 'mode')
  next.state = 'handed'
  settle($, next.id, 'handed')
  await Promise.race([enters($, next), $.clock.sleep(HAND_WAIT)])
}

function stop($, order) {
  // 頼まれてから届くまでに、次の回が始まっていることがある
  if (!mayChat || !turn || order.talk !== talk || order.turn !== turn.number) return
  void $.turn.abort({ turnId: turn.id }).catch(() => {})
}

// 相手が受け取ったと言うまで待つ。つながっていても、断られることがある
async function isHeard($, op, args) {
  const id = ++sends
  const reply = new Promise(done => heard.set(id, done))
  void send($, op, args, id).then(isSent => isSent || heard.get(id)?.(false))
  const isFine = await Promise.race([reply, $.clock.sleep(HEARD_WAIT).then(() => false)])
  heard.delete(id)
  return isFine
}

function tellAsks() {
  isUntold = true
  nudge()
}

// 会話の送りが詰まっていても待たないように、`relay` とは別に送る。
// 許可のフックの中から送ると、回が止められたときに一緒に切られ、カードが残る。始まりのフックから動き続ける
async function announce($) {
  for (;;) {
    while (!isUntold || !mayAsk) await new Promise(done => { nudge = done })
    isUntold = false
    const told = [...asks]
    const open = told.map(({ id, kind, name, input, isBehind, canAllow }) => ({ id, kind, name, input, isBehind, canAllow }))
    if (await isHeard($, 'agent.asks', { talk, asks: open })) continue
    // 一覧に出ず、PC にも出ないまま、サブエージェントが止まる
    letGo(ask => ask.isBehind && told.includes(ask))
    isUntold = true
    await $.clock.sleep(HEARD_WAIT)
  }
}

function letGo(isDue = () => true) {
  const due = asks.filter(isDue)
  // 待つ側が片付けるのは、この後。それまでに送る一覧に、替わった会話のものとして入れない
  asks = asks.filter(ask => !due.includes(ask))
  for (const ask of due) ask.done()
}

function isAsking() {
  return state?.status === 'waiting' && ASKING.includes(state.waitingFor)
}

function shown() {
  const ours = asks.filter(ask => !ask.isBehind)
  for (const ask of ours) ask.isShown = true
  if (ours.length > 0) return
  // 前で動くサブエージェントの確認は、本体と同じに、頼みと同時に PC に出る。前か裏かは、頼みには書いていない
  const front = asks.at(-1)
  if (front === undefined || Date.now() - front.at > SHOWN_WITH) return
  Object.assign(front, { isBehind: false, isShown: true })
  tellAsks()
}

function askOf({ tool_name: name, tool_input: given, agent_id: agent, permission_mode: mode }) {
  const kind = KINDS.get(name) ?? 'permit'
  const input = JSON.stringify(given, (_, value) => typeof value === 'string' ? clean(value) : value) ?? ''
  if (!mayAsk || asks.length >= MOST_ASKS || input.length > LONGEST_ASK) return
  if (kind === 'plan' && !(typeof given?.plan === 'string' && given.plan.trim())) return
  // 計画のモードでは、`claude` は、プラグインの許しを受け取らない
  const canAllow = kind !== 'permit' || mode !== 'plan'
  const isHelpers = agent !== undefined
  return { id: newTalk() + newTalk(), kind, name: clean(name), input, isBehind: isHelpers, canAllow, given, isHelpers, isShown: isAsking(), at: Date.now() }
}

// 何も決めずに手を放すときは undefined
async function held($, ask, beneath, signal) {
  const answer = new Promise(done => { ask.done = done })
  const release = () => ask.done()
  signal.addEventListener('abort', release)
  void beneath.then(under => (under?.decision || under?.preventContinuation) && ask.done(under), release)
  // フックの持ち時間は、`$` の返事を待つ間だけ減らない。ただ待つと、40 秒で打ち切られる
  const brake = $.process.open({ argv: ['/bin/cat'] })
  void brake.then(({ token }) => $.process.read({ token })).then(release, release)
  asks.push(ask)
  tellAsks()
  const got = await answer
  asks = asks.filter(each => each !== ask)
  tellAsks()
  void brake.then(({ token }) => $.process.close({ token })).catch(() => {})
  return got
}

function decisionOf({ kind, given, isHelpers }, { allow, mode, picks, reason }) {
  if (allow === false) {
    const message = reason ? `The user declined this, and said: ${reason}` : 'The user declined this.'
    // PC の「No」と同じに、理由がなければ、そこで止まって待つ。サブエージェントでは、何が止まるか確かめていない
    return { behavior: 'deny', message, ...(reason || isHelpers ? {} : { interrupt: true }) }
  }
  if (kind === 'question') {
    const answers = given.questions.map(({ question }, i) => [question, picks[i].join(', ')])
    return { behavior: 'allow', updatedInput: { ...given, answers: Object.fromEntries(answers) } }
  }
  if (kind !== 'plan') return { behavior: 'allow' }
  // 言わないと、計画に入る前のモードに戻り、承認した人の見込みと違うことがある
  return { behavior: 'allow', updatedInput: given, updatedPermissions: [{ type: 'setMode', mode, destination: 'session' }] }
}

function answer({ id, ...reply }) {
  const ask = asks.find(ask => ask.id === id)
  if (ask === undefined) return
  try {
    ask.done({ decision: decisionOf(ask, reply) })
  } catch {
    // サーバーは、もう一覧から外している
    ask.done()
  }
}

async function listen($) {
  let rest = ''
  let wasAnswered = false
  for (;;) {
    const piece = await $.process.read({ token }).catch(() => ({ exit: {} }))
    if (piece.exit !== undefined) return wasAnswered
    if (piece.stream !== 'stdout' || piece.text === undefined) continue
    const lines = (rest + piece.text).split('\n')
    rest = lines.pop()
    for (const line of lines) {
      try {
        const order = JSON.parse(line)
        if (order.stop !== undefined) stop($, order.stop)
        if (order.say !== undefined) say(order.say)
        if (order.retry !== undefined) retry(order.retry)
        if (order.forget !== undefined) cancel($, order.forget)
        if (order.answer !== undefined) answer(order.answer)
        if (order.release === true) letGo(ask => ask.isBehind)
        if (order.usage !== undefined) {
          mayMeasure = order.usage === true
          void measure($)
        }
        if (order.id > 0) heard.get(order.id)?.(order.error === undefined)
        const { allow, chat } = order
        if (allow === undefined) continue
        wasAnswered = true
        if (allow !== true) isAllowed = false
        else if (!isAllowed) await hello($)
        // 名乗る間に切れたら、次の相手の答えを待つ
        if (isAllowed || allow !== true) setChat(isAllowed && chat === true)
        // 前の版のサーバーは言わない。待たせても、だれも答えない
        mayAsk = mayChat && order.asks === true
        if (mayAsk) tellAsks()
        else letGo()
      } catch {}
    }
  }
}

async function connect($, command) {
  let wait = FIRST_WAIT
  for (;;) {
    let wasAnswered = false
    try {
      token = (await $.process.open({ argv: [command, 'plugin'] })).token
      await send($, 'agent.join', { form: 1 })
      wasAnswered = await listen($)
    } catch {}
    token = null
    isAllowed = mayChat = mayAsk = mayMeasure = false
    giveUp()
    // PC にも出ていないので、待ち続けると、だれにも見えないまま止まる
    letGo(ask => ask.isBehind)
    if (wasAnswered) wait = FIRST_WAIT
    await $.clock.sleep(wait)
    wait = Math.min(wait * 2, LONGEST_WAIT)
  }
}

export function register(on) {
  on('session.start', async ($, e, next) => {
    const started = await next(e)
    const command = await $.env.get('DIVTERM_CLI')
    // 待たずに返す。最初の入力は、このフックが終わるまで待たされる
    if (e.isInteractive && command !== undefined) {
      past = await recall($)
      const known = await recallReply($)
      repliedAt ??= known
      void connect($, command).catch(() => {})
      void relay($).catch(() => {})
      void announce($).catch(() => {})
    }
    return started
  })

  // `/clear` や `/resume` では `session.start` が来ない
  on('session.load', async ($, e, next) => {
    const loaded = await next(e)
    if (loaded.id !== undefined) {
      session = loaded.id
      isSaved = false
      talk = newTalk()
      tell($, { type: 'switch', session })
      void save($)
      forget()
      for (const say of says) if (say.state === 'waiting') lose(say, 'moved')
      letGo()
      tellAsks()
      readAll()
    }
    return loaded
  })

  on('session.compact', async ($, e, next) => {
    const done = await next(e)
    if (e.agentId === undefined && e.trigger !== 'precompute') {
      readAll()
      isSettling = true
    }
    return done
  })

  on('session.state', async ($, e, next) => {
    state = { status: e.status, waitingFor: e.waitingFor ?? null }
    // 終わりの知らせが来ないサブエージェントを、残さない
    if (e.status === 'idle') {
      helpers.clear()
      turn ??= null
    }
    tell($, { type: 'state', ...state })
    readNew()
    // PC で答えても、待っているフックには知らされない。確認が出る前の「作業中」では放さない
    if (isAsking()) shown()
    else letGo(ask => ask.isShown && !ask.isBehind)
    return next(e)
  })

  on('turn.start', async ($, e, next) => {
    if (e.agentId === undefined) {
      isRunning = true
      enter(e.turnId)
      tell($, { type: 'turn' })
      void save($)
      wake()
    } else helpers.add(e.agentId)
    return next(e)
  })

  on('turn.complete', async ($, e, next) => {
    if (e.agentId === undefined) {
      isRunning = false
      // 次の回の始まりより後に来ても、次の回を止められるように
      if (!turn || turn.id === e.turnId) turn = null
      last = { reason: e.reason, at: Date.now() }
      tell($, { type: 'end', ...last })
      void save($)
      overAt = last.at
      readNew()
      letGo(ask => !ask.isBehind)
    } else helpers.delete(e.agentId)
    return next(e)
  })

  on('turn.step', async function* ($, e, next) {
    if (e.agentId === undefined) enter(e.turnId)
    if (e.agentId !== undefined || !keepsChat) {
      const response = yield* next(e)
      replied($, response)
      return response
    }
    const mine = begin()
    try {
      const pieces = next(e)
      for await (const piece of pieces) {
        take(mine, piece)
        yield piece
      }
      const response = await pieces.result
      replied($, response)
      return response
    } finally {
      finish(mine)
      if (mine === step) readNew()
    }
  })

  on('session.measure', async ($, e, next) => {
    void measure($)
    return next(e)
  })

  on('classic.PermissionRequest', async ($, e, next) => {
    // 利用者が自分で書いた許可のフックが、この後ろにいる
    const beneath = next(e)
    const ask = askOf(e)
    return (ask && await held($, ask, beneath, next.signal)) ?? beneath
  })
}
