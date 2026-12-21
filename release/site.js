const $ = selector => document.querySelector(selector)
const menu = $('#menu')
const links = $('#links')

function setMenu(open) {
  if (!menu || !links) return
  menu.setAttribute('aria-expanded', String(open))
  links.classList.toggle('open', open)
}

if (menu && links) {
  menu.onclick = () => setMenu(menu.getAttribute('aria-expanded') !== 'true')
  links.addEventListener('click', event => {
    if (event.target.closest('a')) setMenu(false)
  })
  document.addEventListener('click', event => {
    if (!menu.contains(event.target) && !links.contains(event.target)) setMenu(false)
  })
  document.addEventListener('keydown', event => {
    if (event.key === 'Escape' && menu.getAttribute('aria-expanded') === 'true') {
      setMenu(false)
      menu.focus()
    }
  })
}

// ---- Manifest & Download Controls ----
const copyBtn = $('#copy')
const statusLine = $('#status')
const downloadAndroid = $('#download-android')
const downloadMacos = $('#download-macos')

let manifestData = null
let copyState = 'idle'
let copyTimer = 0
let statusState = { kind: 'empty', name: '' }

function renderCopyButton() {
  if (!copyBtn) return
  if (copyState === 'copied') copyBtn.textContent = localize('Copied', '已复制')
  else if (copyState === 'manual') copyBtn.textContent = localize('Select & copy', '请手动复制')
  else copyBtn.textContent = localize('Copy', '复制')
}

function renderStatus() {
  if (!statusLine) return
  switch (statusState.kind) {
    case 'local_hint':
      statusLine.textContent = localize(
        `Local build ready (${statusState.name}). Open it from ~/herdr-files/ or host a release URL in manifest.json.`,
        `本机体验包已就绪（${statusState.name}）。可在 ~/herdr-files/ 直接安装，或上传后填入 manifest.json 链接。`
      )
      break
    case 'manifest_error':
      statusLine.textContent = localize(
        'Manifest unavailable. Local packages remain under ~/herdr-files/.',
        '暂无法读取发布清单，本机体验包位于 ~/herdr-files/。'
      )
      break
    default:
      statusLine.textContent = ''
  }
}

function renderReleaseNotes(raw) {
  const box = $('#release-notes')
  const body = $('#release-notes-body')
  if (!box || !body || typeof raw !== 'string' || !raw.trim()) return

  const blocks = raw.trim().split(/\n\s*\n(?=v\d+\.\d+\.\d+[：:])/).slice(0, 2)
  if (!blocks.length) return

  body.textContent = ''
  for (const block of blocks) {
    const lines = block.split('\n').map(line => line.trim()).filter(Boolean)
    if (!lines.length) continue
    const heading = document.createElement('span')
    heading.className = 'rn-version'
    heading.textContent = lines[0].replace(/[：:]\s*$/, '')
    body.append(heading)
    if (lines.length > 1) {
      const list = document.createElement('ul')
      list.className = 'rn-list'
      for (const item of lines.slice(1)) {
        const li = document.createElement('li')
        li.textContent = item.replace(/^\d+\.\s*/, '')
        list.append(li)
      }
      body.append(list)
    }
  }
  box.hidden = !body.childElementCount
}

function applyManifest(data) {
  manifestData = data
  const ver = 'v' + (data.version || '0.1.0')
  const vBadge = $('#version')
  if (vBadge) vBadge.textContent = ver
  const heroVer = $('#hero-version')
  if (heroVer) heroVer.textContent = ver

  const android = data.platforms?.android
  if (android) {
    const am = $('#android-meta')
    if (am) am.textContent = `· ${ver} (${data.version_code || 1}) · ${Number(android.mib || 0).toFixed(1)} MiB`
    const ap = $('#android-path')
    if (ap && android.filename) ap.textContent = `~/herdr-files/${android.filename}`
    const ha = $('#hash-android')
    if (ha && android.sha256) {
      ha.querySelector('code').textContent = android.sha256
      ha.hidden = false
    }
  }

  const macos = data.platforms?.macos
  if (macos) {
    const mm = $('#macos-meta')
    if (mm) mm.textContent = `· ${ver} · ${Number(macos.mib || 0).toFixed(1)} MiB`
    const mp = $('#macos-path')
    if (mp && macos.filename) mp.textContent = `~/herdr-files/${macos.filename}`
    const hm = $('#hash-macos')
    if (hm && macos.sha256) {
      hm.querySelector('code').textContent = macos.sha256
      hm.hidden = false
    }
  }

  renderReleaseNotes(data.release_notes)
}

async function loadRelease() {
  if (window.__BOARD17_MANIFEST__) {
    applyManifest(window.__BOARD17_MANIFEST__)
    return
  }
  try {
    const resp = await fetch('manifest.json', { cache: 'no-store', signal: AbortSignal.timeout(15000) })
    if (!resp.ok) throw new Error('HTTP ' + resp.status)
    const data = await resp.json()
    applyManifest(data)
  } catch {
    statusState = { kind: 'manifest_error', name: '' }
    renderStatus()
  }
}

function handlePlatformDownload(platformKey, fallbackName) {
  const item = manifestData?.platforms?.[platformKey]
  const url = item?.url
  const name = item?.filename || fallbackName
  if (url && /^https:\/\//.test(url)) {
    const link = document.createElement('a')
    link.href = url
    link.download = name
    document.body.append(link)
    link.click()
    link.remove()
    return
  }
  statusState = { kind: 'local_hint', name }
  renderStatus()
}

if (downloadAndroid) {
  downloadAndroid.onclick = () => handlePlatformDownload('android', '17board-v0.1.0-android.apk')
}
if (downloadMacos) {
  downloadMacos.onclick = () => handlePlatformDownload('macos', '17board-v0.1.0-macos.zip')
}

if (copyBtn) {
  copyBtn.onclick = async () => {
    const source = $('#commands')
    if (!source) return
    clearTimeout(copyTimer)
    try {
      await navigator.clipboard.writeText(source.textContent)
      copyState = 'copied'
    } catch {
      window.getSelection()?.selectAllChildren(source)
      copyState = 'manual'
    }
    renderCopyButton()
    copyTimer = setTimeout(() => {
      copyState = 'idle'
      renderCopyButton()
    }, 2200)
  }
}

loadRelease()

// ---- Searchable Feature Guide ----
const search = $('#find-feature')
const topics = [...document.querySelectorAll('[data-topic]')]
const groups = [...document.querySelectorAll('[data-group]')].map(panel => ({
  panel,
  title: panel.querySelector('summary').textContent.toLowerCase(),
  entries: [...panel.querySelectorAll('dl > div')].map(row => ({ row, text: row.textContent.toLowerCase() })),
}))
let topic = 'all'

function filterFeatures() {
  if (!search) return
  const words = search.value.toLowerCase().trim().split(/\s+/).filter(Boolean)
  let total = 0
  let categories = 0
  for (const { panel, title, entries } of groups) {
    const included = topic === 'all' || panel.dataset.group === topic
    const direct = entries.some(({ text }) => words.every(word => text.includes(word)))
    let matchesCount = 0
    for (const { row, text } of entries) {
      row.hidden = !included || !words.every(word => text.includes(word) || (!direct && title.includes(word)))
      if (!row.hidden) matchesCount++
    }
    panel.hidden = !matchesCount
    if (matchesCount) categories++
    total += matchesCount
  }
  for (const { panel } of groups) {
    panel.open = !panel.hidden && (words.length > 0 || categories === 1)
  }
  for (const button of topics) button.setAttribute('aria-pressed', String(button.dataset.topic === topic))
  const noResults = $('#no-results')
  if (noResults) noResults.hidden = total !== 0
  const countEl = $('#feature-count')
  if (countEl) {
    countEl.textContent = localize(
      categories + (categories === 1 ? ' topic' : ' topics') + ' · ' + total + (total === 1 ? ' feature' : ' features'),
      categories + ' 组功能 · ' + total + ' 项能力'
    )
  }
}

function selectTopic(id) {
  topic = id
  if (search) search.value = ''
  filterFeatures()
}

for (const button of topics) button.onclick = () => selectTopic(button.dataset.topic)
if (search) {
  search.oninput = () => {
    topic = 'all'
    filterFeatures()
  }
}

function showLinkedFeature() {
  const group = groups.find(({ panel }) => '#' + panel.id === location.hash)
  if (!group) return
  selectTopic('all')
  group.panel.open = true
  group.panel.scrollIntoView()
}

window.addEventListener('hashchange', showLinkedFeature)
const featureTools = $('#feature-tools')
if (featureTools) featureTools.hidden = false
showLinkedFeature()

// ---- Interactive Ink Sandbox (matching 17board midpoint Bézier engine) ----
const canvas = $('#demo-canvas')
const readout = $('#sandbox-readout')
const toolButtons = [...document.querySelectorAll('.tool-btn[data-tool]')]
const swatchButtons = [...document.querySelectorAll('.swatch-btn[data-color]')]
const presetButtons = [...document.querySelectorAll('.chapters button[data-preset]')]

const paperModes = ['dotGrid', 'grid', 'ruled', 'blank']
let paperIdx = 0
let activeTool = 'pen'
let activeColorMode = 'ink'
let strokes = []
let currentStroke = null
let activePointerId = null
let canvasWidth = 640
let canvasHeight = 360

function isDarkTheme() {
  return document.documentElement.dataset.theme === 'dark'
}

function resolveInkColor(mode) {
  if (mode === 'ink') return isDarkTheme() ? '#F5F5F7' : '#1C1C1E'
  return mode
}

function hashUnit(seed, index) {
  let h = (seed ^ Math.imul(index, 0x9e3779b9)) >>> 0
  h = Math.imul(h ^ (h >>> 16), 0x7feb352d) >>> 0
  h = Math.imul(h ^ (h >>> 15), 0x846ca68b) >>> 0
  h = (h ^ (h >>> 16)) >>> 0
  return (h & 0xffff) / 32767.5 - 1.0
}

function smoothstep(t) {
  const x = Math.max(0, Math.min(1, t))
  return x * x * (3 - 2 * x)
}

function buildInkOutline(stroke) {
  const raw = stroke.points
  if (!raw || raw.length === 0) return []
  const tool = stroke.tool
  const cfg = {
    pen: { streamline: 0.42, minP: 0.36, maxP: 1.38, minV: 0.52, maxV: 1.22, ts: 0.12, tsMin: 0.30, te: 0.16, teMin: 0.18, grain: 0, constant: false },
    marker: { streamline: 0.48, minP: 0.78, maxP: 1.18, minV: 0.84, maxV: 1.08, ts: 0.05, tsMin: 0.76, te: 0.07, teMin: 0.70, grain: 0, constant: false },
    highlighter: { streamline: 0.55, minP: 0.96, maxP: 1.04, minV: 1, maxV: 1, ts: 0, tsMin: 1, te: 0, teMin: 1, grain: 0, constant: true },
    pencil: { streamline: 0.28, minP: 0.44, maxP: 1.36, minV: 0.60, maxV: 1.14, ts: 0.10, tsMin: 0.45, te: 0.14, teMin: 0.30, grain: 0.09, constant: false },
  }[tool] || { streamline: 0.42, minP: 0.36, maxP: 1.38, minV: 0.52, maxV: 1.22, ts: 0.12, tsMin: 0.30, te: 0.16, teMin: 0.18, grain: 0, constant: false }

  const baseR = Math.max(0.5, stroke.size * 0.5)
  const filtered = [raw[0]]
  for (let i = 1; i < raw.length; i++) {
    const prev = filtered[filtered.length - 1]
    const dx = raw[i].x - prev.x
    const dy = raw[i].y - prev.y
    if (Math.hypot(dx, dy) >= 0.4 || i === raw.length - 1) filtered.push(raw[i])
  }

  if (filtered.length < 2) {
    const c = filtered[0]
    const pts = []
    for (let i = 0; i < 12; i++) {
      const a = (Math.PI * 2 * i) / 12
      pts.push({ x: c.x + Math.cos(a) * baseR, y: c.y + Math.sin(a) * baseR })
    }
    return pts
  }

  const pos = [ { x: filtered[0].x, y: filtered[0].y } ]
  const alpha = 1 - cfg.streamline
  for (let i = 1; i < filtered.length - 1; i++) {
    const p = pos[i - 1]
    pos.push({ x: p.x + (filtered[i].x - p.x) * alpha, y: p.y + (filtered[i].y - p.y) * alpha })
  }
  const last = filtered[filtered.length - 1]
  pos.push({ x: last.x, y: last.y })

  const arc = [0]
  for (let i = 1; i < pos.length; i++) {
    arc.push(arc[i - 1] + Math.hypot(pos[i].x - pos[i - 1].x, pos[i].y - pos[i - 1].y))
  }
  const totalLen = arc[arc.length - 1]
  if (totalLen < 0.8) {
    const c = pos[0]
    const pts = []
    for (let i = 0; i < 12; i++) {
      const a = (Math.PI * 2 * i) / 12
      pts.push({ x: c.x + Math.cos(a) * baseR, y: c.y + Math.sin(a) * baseR })
    }
    return pts
  }

  let minP = Infinity
  let maxP = -Infinity
  for (const pt of filtered) {
    if (pt.p < minP) minP = pt.p
    if (pt.p > maxP) maxP = pt.p
  }
  const hasPressure = (maxP - minP) > 0.04

  const radii = []
  let sm = 1.0
  for (let i = 0; i < filtered.length; i++) {
    let f = 1.0
    if (!cfg.constant) {
      if (hasPressure) {
        const p = Math.pow(Math.max(0.02, Math.min(1, filtered[i].p)), 0.72)
        const rawF = cfg.minP + (cfg.maxP - cfg.minP) * p
        sm = i === 0 ? rawF : sm * 0.55 + rawF * 0.45
        f = sm
      } else if (i === 0) {
        sm = 0.92
        f = sm
      } else {
        const dist = Math.hypot(pos[i].x - pos[i - 1].x, pos[i].y - pos[i - 1].y)
        const dt = Math.max(1, filtered[i].t - filtered[i - 1].t)
        const normV = Math.min(1, (dist / dt) / 1.45)
        const rawF = cfg.maxV - (cfg.maxV - cfg.minV) * normV
        sm = sm * 0.65 + rawF * 0.35
        f = sm
      }
    }
    const s = arc[i]
    if (cfg.ts > 0 && s < totalLen * cfg.ts) {
      f *= cfg.tsMin + (1 - cfg.tsMin) * smoothstep(s / Math.max(0.01, totalLen * cfg.ts))
    }
    const rem = totalLen - s
    if (cfg.te > 0 && rem < totalLen * cfg.te) {
      f *= cfg.teMin + (1 - cfg.teMin) * smoothstep(rem / Math.max(0.01, totalLen * cfg.te))
    }
    if (cfg.grain > 0) {
      f *= 1 + hashUnit(stroke.seed || 7, i) * cfg.grain
    }
    radii.push(Math.max(0.4, baseR * f))
  }

  let tx = 1
  let ty = 0
  const left = []
  const right = []
  const normals = []
  for (let i = 0; i < pos.length; i++) {
    const a = i === 0 ? pos[0] : pos[i - 1]
    const b = i === pos.length - 1 ? pos[pos.length - 1] : pos[i + 1]
    const dx = b.x - a.x
    const dy = b.y - a.y
    const len = Math.hypot(dx, dy)
    if (len >= 1e-5) {
      tx = dx / len
      ty = dy / len
    }
    const nx = -ty
    const ny = tx
    normals.push({ x: nx, y: ny })
    left.push({ x: pos[i].x + nx * radii[i], y: pos[i].y + ny * radii[i] })
    right.push({ x: pos[i].x - nx * radii[i], y: pos[i].y - ny * radii[i] })
  }

  const out = [...left]
  const endN = normals[normals.length - 1]
  const endA = Math.atan2(endN.y, endN.x)
  for (let i = 1; i < 4; i++) {
    const ang = endA - Math.PI * (i / 4)
    out.push({ x: pos[pos.length - 1].x + Math.cos(ang) * radii[radii.length - 1], y: pos[pos.length - 1].y + Math.sin(ang) * radii[radii.length - 1] })
  }
  for (let i = right.length - 1; i >= 0; i--) out.push(right[i])
  const startA = Math.atan2(-normals[0].y, -normals[0].x)
  for (let i = 1; i < 4; i++) {
    const ang = startA - Math.PI * (i / 4)
    out.push({ x: pos[0].x + Math.cos(ang) * radii[0], y: pos[0].y + Math.sin(ang) * radii[0] })
  }
  return out
}

function drawOutlinePath(ctx, pts) {
  if (pts.length < 3) return
  const n = pts.length
  ctx.beginPath()
  ctx.moveTo((pts[n - 1].x + pts[0].x) * 0.5, (pts[n - 1].y + pts[0].y) * 0.5)
  for (let i = 0; i < n; i++) {
    const c = pts[i]
    const next = pts[(i + 1) % n]
    ctx.quadraticCurveTo(c.x, c.y, (c.x + next.x) * 0.5, (c.y + next.y) * 0.5)
  }
  ctx.closePath()
}

function outlineToSvgD(pts) {
  if (pts.length < 3) return ''
  const n = pts.length
  const sx = ((pts[n - 1].x + pts[0].x) * 0.5).toFixed(2)
  const sy = ((pts[n - 1].y + pts[0].y) * 0.5).toFixed(2)
  let d = `M ${sx} ${sy}`
  for (let i = 0; i < n; i++) {
    const c = pts[i]
    const next = pts[(i + 1) % n]
    d += ` Q ${c.x.toFixed(2)} ${c.y.toFixed(2)} ${((c.x + next.x) * 0.5).toFixed(2)} ${((c.y + next.y) * 0.5).toFixed(2)}`
  }
  return d + ' Z'
}

function renderPaper(ctx, w, h) {
  const dark = isDarkTheme()
  ctx.fillStyle = dark ? '#141518' : '#FBFBFD'
  ctx.fillRect(0, 0, w, h)
  const mode = paperModes[paperIdx]
  if (mode === 'blank') return
  const gridColor = dark ? '#2C2F36' : '#D8DCE3'
  const step = 28
  if (mode === 'dotGrid') {
    ctx.fillStyle = gridColor
    for (let y = step / 2; y < h; y += step) {
      for (let x = step / 2; x < w; x += step) {
        ctx.beginPath()
        ctx.arc(x, y, 1.15, 0, Math.PI * 2)
        ctx.fill()
      }
    }
  } else if (mode === 'grid') {
    ctx.strokeStyle = gridColor
    ctx.lineWidth = 0.75
    ctx.globalAlpha = dark ? 0.65 : 0.75
    ctx.beginPath()
    for (let x = 0; x <= w; x += step) {
      ctx.moveTo(x + 0.5, 0)
      ctx.lineTo(x + 0.5, h)
    }
    for (let y = 0; y <= h; y += step) {
      ctx.moveTo(0, y + 0.5)
      ctx.lineTo(w, y + 0.5)
    }
    ctx.stroke()
    ctx.globalAlpha = 1
  } else if (mode === 'ruled') {
    ctx.strokeStyle = gridColor
    ctx.lineWidth = 0.9
    ctx.beginPath()
    for (let y = 36; y < h; y += 34) {
      ctx.moveTo(0, y + 0.5)
      ctx.lineTo(w, y + 0.5)
    }
    ctx.stroke()
  }
}

function renderSandbox() {
  if (!canvas) return
  const ctx = canvas.getContext('2d')
  if (!ctx) return
  const dpr = Math.min(window.devicePixelRatio || 1, 2)
  ctx.setTransform(dpr, 0, 0, dpr, 0, 0)
  renderPaper(ctx, canvasWidth, canvasHeight)

  const dark = isDarkTheme()
  const list = currentStroke ? [...strokes, currentStroke] : strokes
  for (const s of list) {
    const pts = buildInkOutline(s)
    if (pts.length < 3) continue
    ctx.save()
    ctx.fillStyle = resolveInkColor(s.colorMode)
    if (s.tool === 'highlighter') {
      ctx.globalAlpha = dark ? 0.38 : 0.34
      ctx.globalCompositeOperation = dark ? 'source-over' : 'multiply'
    } else if (s.tool === 'pencil') {
      ctx.globalAlpha = 0.74
    } else {
      ctx.globalAlpha = 1
    }
    drawOutlinePath(ctx, pts)
    ctx.fill()
    ctx.restore()
  }
  updateReadout()
}

function toolDisplayName(tool) {
  switch (tool) {
    case 'pen': return localize('Pen', '钢笔')
    case 'marker': return localize('Marker', '马克笔')
    case 'highlighter': return localize('Highlighter', '荧光笔')
    case 'pencil': return localize('Pencil', '铅笔')
    case 'eraser': return localize('Eraser', '橡皮擦')
    default: return tool
  }
}

function updateReadout() {
  if (!readout) return
  const count = strokes.length
  const unit = localize(count === 1 ? ' stroke' : ' strokes', ' 笔')
  readout.textContent = `${count}${unit} · ${toolDisplayName(activeTool)}`
}

function updateSwatchVisuals() {
  for (const btn of swatchButtons) {
    const mode = btn.dataset.color
    const dot = btn.querySelector('.swatch-dot')
    if (dot && mode === 'ink') dot.style.background = resolveInkColor('ink')
    btn.setAttribute('aria-pressed', String(mode === activeColorMode))
  }
}

function setSandboxTool(next) {
  activeTool = next
  for (const btn of toolButtons) {
    btn.setAttribute('aria-pressed', String(btn.dataset.tool === activeTool))
  }
  for (const btn of presetButtons) {
    if (btn.dataset.preset === activeTool) btn.setAttribute('aria-current', 'step')
    else btn.removeAttribute('aria-current')
  }
  if (canvas) canvas.style.cursor = activeTool === 'eraser' ? 'cell' : 'crosshair'
  updateReadout()
}

function eraseNear(x, y) {
  const radius = 18
  const prevLen = strokes.length
  strokes = strokes.filter(s => {
    for (const pt of s.points) {
      if (Math.hypot(pt.x - x, pt.y - y) <= radius + s.size * 0.5) return false
    }
    return true
  })
  if (strokes.length !== prevLen) renderSandbox()
}

function seedWelcomeStroke() {
  const w = canvasWidth
  const h = canvasHeight
  const cx = w * 0.5
  const cy = h * 0.5
  const makeCurve = (pts, tStart) => pts.map((pt, i) => ({
    x: cx + pt[0],
    y: cy + pt[1],
    p: pt[2],
    t: tStart + i * 18,
  }))
  strokes = [
    {
      tool: 'highlighter',
      colorMode: '#FFCC00',
      size: 22,
      seed: 11,
      points: makeCurve([[-132, 16, 0.5], [-40, 12, 0.5], [52, 14, 0.5], [132, 10, 0.5]], 0),
    },
    {
      tool: 'pen',
      colorMode: '#0A84FF',
      size: 4.5,
      seed: 23,
      points: makeCurve([
        [-126, 26, 0.3], [-96, -24, 0.65], [-56, -40, 0.85], [-20, -10, 0.62],
        [14, 18, 0.78], [58, -16, 0.55], [96, -6, 0.72], [126, -22, 0.32],
      ], 100),
    },
  ]
}

function resizeSandbox() {
  if (!canvas) return
  const rect = canvas.parentElement.getBoundingClientRect()
  if (rect.width <= 0 || rect.height <= 0) return
  canvasWidth = rect.width
  canvasHeight = rect.height
  const dpr = Math.min(window.devicePixelRatio || 1, 2)
  canvas.width = Math.round(canvasWidth * dpr)
  canvas.height = Math.round(canvasHeight * dpr)
  renderSandbox()
}

if (canvas) {
  const rect = canvas.parentElement.getBoundingClientRect()
  if (rect.width > 0) canvasWidth = rect.width
  if (rect.height > 0) canvasHeight = rect.height
  seedWelcomeStroke()
  resizeSandbox()

  if (typeof ResizeObserver !== 'undefined') {
    new ResizeObserver(resizeSandbox).observe(canvas.parentElement)
  } else {
    window.addEventListener('resize', resizeSandbox)
  }

  const pointerPos = event => {
    const r = canvas.getBoundingClientRect()
    return { x: event.clientX - r.left, y: event.clientY - r.top }
  }

  canvas.addEventListener('pointerdown', event => {
    if (activePointerId !== null) return
    activePointerId = event.pointerId
    canvas.setPointerCapture?.(event.pointerId)
    const pt = pointerPos(event)
    if (activeTool === 'eraser') {
      eraseNear(pt.x, pt.y)
      return
    }
    const baseSize = activeTool === 'highlighter' ? 20 : activeTool === 'marker' ? 7.5 : activeTool === 'pencil' ? 3.8 : 4.0
    const p = event.pointerType === 'pen' && event.pressure > 0 ? event.pressure : 0.5
    currentStroke = {
      tool: activeTool,
      colorMode: activeColorMode,
      size: baseSize,
      seed: strokes.length * 13 + 7,
      points: [{ x: pt.x, y: pt.y, p, t: performance.now() }],
    }
    renderSandbox()
  })

  canvas.addEventListener('pointermove', event => {
    if (event.pointerId !== activePointerId) return
    const pt = pointerPos(event)
    if (activeTool === 'eraser') {
      eraseNear(pt.x, pt.y)
      return
    }
    if (!currentStroke) return
    const p = event.pointerType === 'pen' && event.pressure > 0 ? event.pressure : 0.5
    currentStroke.points.push({ x: pt.x, y: pt.y, p, t: performance.now() })
    renderSandbox()
  })

  const finishPointer = event => {
    if (event.pointerId !== activePointerId) return
    activePointerId = null
    if (currentStroke && currentStroke.points.length > 0) {
      strokes.push(currentStroke)
      currentStroke = null
      renderSandbox()
    }
  }
  canvas.addEventListener('pointerup', finishPointer)
  canvas.addEventListener('pointercancel', finishPointer)

  for (const btn of toolButtons) btn.onclick = () => setSandboxTool(btn.dataset.tool)
  for (const btn of swatchButtons) {
    btn.onclick = () => {
      activeColorMode = btn.dataset.color
      if (activeTool === 'eraser') setSandboxTool('pen')
      updateSwatchVisuals()
    }
  }
  for (const btn of presetButtons) {
    btn.onclick = () => {
      const preset = btn.dataset.preset
      if (preset === 'paper') {
        paperIdx = (paperIdx + 1) % paperModes.length
        renderSandbox()
        return
      }
      setSandboxTool(preset)
      if (preset === 'highlighter') activeColorMode = '#FFCC00'
      else if (preset === 'pen') activeColorMode = '#0A84FF'
      else activeColorMode = 'ink'
      updateSwatchVisuals()
    }
  }

  const undoBtn = $('#sandbox-undo')
  if (undoBtn) {
    undoBtn.onclick = () => {
      if (strokes.length === 0) return
      strokes.pop()
      renderSandbox()
    }
  }
  const clearBtn = $('#sandbox-clear')
  if (clearBtn) {
    clearBtn.onclick = () => {
      strokes = []
      renderSandbox()
    }
  }
  const svgBtn = $('#sandbox-svg')
  if (svgBtn) {
    svgBtn.onclick = () => {
      const bg = isDarkTheme() ? '#141518' : '#FBFBFD'
      const paths = strokes.map(s => {
        const d = outlineToSvgD(buildInkOutline(s))
        if (!d) return ''
        const alpha = s.tool === 'highlighter' ? '0.35' : s.tool === 'pencil' ? '0.74' : '1'
        const blend = s.tool === 'highlighter' && !isDarkTheme() ? ' style="mix-blend-mode:multiply"' : ''
        return `  <path d="${d}" fill="${resolveInkColor(s.colorMode)}" fill-opacity="${alpha}"${blend}/>`
      }).filter(Boolean).join('\n')
      const svg = `<?xml version="1.0" encoding="UTF-8"?>\n<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ${canvasWidth.toFixed(0)} ${canvasHeight.toFixed(0)}" width="${canvasWidth.toFixed(0)}" height="${canvasHeight.toFixed(0)}">\n  <rect width="100%" height="100%" fill="${bg}"/>\n${paths}\n</svg>\n`
      const blob = new Blob([svg], { type: 'image/svg+xml' })
      const url = URL.createObjectURL(blob)
      const a = document.createElement('a')
      a.href = url
      a.download = '17board-sketch.svg'
      document.body.append(a)
      a.click()
      a.remove()
      setTimeout(() => URL.revokeObjectURL(url), 10000)
    }
  }
}

document.addEventListener('themechange', () => {
  updateSwatchVisuals()
  renderSandbox()
})

document.addEventListener('locale', () => {
  if (menu) menu.setAttribute('aria-label', localize('Menu', '导航菜单'))
  if (search) {
    search.placeholder = localize('Search pressure, lasso, SVG…', '搜索压感、套索、SVG…')
    search.setAttribute('aria-label', localize('Search all features', '搜索全部功能'))
  }
  renderCopyButton()
  renderStatus()
  updateSwatchVisuals()
  updateReadout()
  const opened = groups.filter(({ panel }) => panel.open)
  filterFeatures()
  for (const { panel } of opened) panel.open = true
})
