// Serve release/ on localhost:18783 and set PLAYWRIGHT_DIR + CHROME_PATH.
const assert = require('node:assert/strict')
const { createHash } = require('node:crypto')
const { readFileSync } = require('node:fs')
const { chromium } = require(process.env.PLAYWRIGHT_DIR || 'playwright-core')
const data = require('../release/manifest.json')
const digest = bytes => createHash('sha256').update(bytes).digest('hex')
const base = process.argv[2] || 'http://127.0.0.1:18783/'

async function test(browser) {
  const page = await browser.newPage({ locale: 'en', acceptDownloads: true })
  const errors = []
  page.on('pageerror', e => errors.push(e.message))

  const androidParts = [Buffer.from('android-first'), Buffer.from('android-second')]
  const macosParts = [Buffer.from('macos-first'), Buffer.from('macos-second')]
  const windowsParts = [Buffer.from('windows-first'), Buffer.from('windows-second')]
  const androidCombined = Buffer.concat(androidParts)
  const macosCombined = Buffer.concat(macosParts)
  const windowsCombined = Buffer.concat(windowsParts)
  let androidFailures = 0
  let androidMode = 'broken'

  const androidFixture = {
    filename: '17board-test-android.apk',
    bytes: androidCombined.length,
    mib: Number((androidCombined.length / 1048576).toFixed(2)),
    sha256: digest(androidCombined),
    url: '',
    chunks: androidParts.map((part, i) => ({ path: 'test-android-part-' + i, bytes: part.length, sha256: digest(part) })),
  }
  const macosFixture = {
    filename: '17board-test-macos.dmg',
    bytes: macosCombined.length,
    mib: Number((macosCombined.length / 1048576).toFixed(2)),
    sha256: digest(macosCombined),
    url: '',
    chunks: macosParts.map((part, i) => ({ path: 'test-macos-part-' + i, bytes: part.length, sha256: digest(part) })),
  }
  const windowsFixture = {
    status: 'ready',
    filename: '17board-test-windows-setup.exe',
    bytes: windowsCombined.length,
    mib: Number((windowsCombined.length / 1048576).toFixed(2)),
    sha256: digest(windowsCombined),
    url: '',
    chunks: windowsParts.map((part, i) => ({ path: 'test-windows-part-' + i, bytes: part.length, sha256: digest(part) })),
  }
  const manifestFixture = {
    ...data,
    release_notes: 'v0.2.0：\n1. 中文更新说明测试条目。',
    release_notes_en: 'v0.2.0:\n1. English release notes fixture entry.',
    platforms: {
      ...data.platforms,
      android: androidFixture,
      macos: macosFixture,
      windows: windowsFixture,
    },
  }

  await page.route('**/manifest.json', route => route.fulfill({ json: manifestFixture }))
  await page.route('**/test-android-part-*', route => {
    const i = Number(new URL(route.request().url()).pathname.slice(-1))
    if (!i && androidMode === 'broken') {
      androidFailures++
      return route.fulfill({ body: Buffer.from('corrupt') })
    }
    return route.fulfill({ body: androidParts[i] })
  })
  await page.route('**/test-macos-part-*', route => {
    const i = Number(new URL(route.request().url()).pathname.slice(-1))
    return route.fulfill({ body: macosParts[i] })
  })
  await page.route('**/test-windows-part-*', route => {
    const i = Number(new URL(route.request().url()).pathname.slice(-1))
    return route.fulfill({ body: windowsParts[i] })
  })

  await page.goto(base, { waitUntil: 'networkidle' })
  const panels = page.locator('#features details')
  assert.equal(await panels.count(), 6)
  assert.equal(await page.locator('#features dt').count(), 24)
  assert.equal(await page.locator('#release-notes').isVisible(), true)
  assert.equal(await page.locator('#hash-android').isVisible(), true)
  assert.equal(await page.locator('#hash-macos').isVisible(), true)
  assert.equal(await page.locator('#hash-windows').isVisible(), true)

  const androidSha = await page.textContent('#hash-android code')
  assert.equal(androidSha.trim(), androidFixture.sha256)
  const macosSha = await page.textContent('#hash-macos code')
  assert.equal(macosSha.trim(), macosFixture.sha256)
  const windowsSha = await page.textContent('#hash-windows code')
  assert.equal(windowsSha.trim(), windowsFixture.sha256)

  // Bilingual release notes switch
  assert.match(await page.textContent('#release-notes-body'), /English release notes fixture/)
  await page.click('#language')
  assert.match(await page.textContent('#release-notes-body'), /中文更新说明测试条目/)
  await page.click('#language')
  assert.match(await page.textContent('#release-notes-body'), /English release notes fixture/)

  const enDesc = await page.getAttribute('meta[name="description"]', 'content')
  for (const lang of ['en', 'zh']) {
    await page.locator('#features details').evaluateAll(nodes => nodes.forEach(node => { node.open = true }))
    assert.equal(await page.locator('#features dd > [lang=' + lang + ']:visible').count(), 24)
    assert.equal(await page.getAttribute('html', 'lang'), lang)
    for (const width of [320, 375, 390, 768, 900, 1024, 1280, 1440]) {
      await page.setViewportSize({ width, height: 860 })
      const issues = await page.evaluate(() => {
        const problems = []
        if (document.documentElement.scrollWidth > innerWidth) {
          problems.push('horizontal overflow: ' + document.documentElement.scrollWidth + '>' + innerWidth)
        }
        for (const el of document.querySelectorAll('a,button,summary,input')) {
          const rect = el.getBoundingClientRect()
          if (rect.width && (rect.width < 44 || rect.height < 44)) {
            problems.push(el.tagName + '(' + Math.round(rect.width) + 'x' + Math.round(rect.height) + '): ' + el.outerHTML.slice(0, 80))
          }
        }
        return problems
      })
      assert.deepEqual(issues, [], lang + ' ' + width + ' ' + JSON.stringify(issues))
    }
    await page.click('#language')
  }

  // Theme toggle & cross-page persistence
  const initialTheme = await page.getAttribute('html', 'data-theme')
  const toggledTheme = initialTheme === 'dark' ? 'light' : 'dark'
  await page.click('#theme')
  assert.equal(await page.getAttribute('html', 'data-theme'), toggledTheme)
  const themeBg = await page.evaluate(() => getComputedStyle(document.body).backgroundColor)
  assert.equal(themeBg, toggledTheme === 'dark' ? 'rgb(20, 21, 24)' : 'rgb(251, 251, 253)')

  // Copy button dynamic locale repaint + meta description sync
  await page.click('#copy')
  await page.click('#language')
  assert.match(await page.textContent('#copy'), /已复制|请手动复制/)
  const zhDesc = await page.getAttribute('meta[name="description"]', 'content')
  assert.notEqual(zhDesc, enDesc)
  await page.click('#language')
  assert.equal(await page.getAttribute('meta[name="description"]', 'content'), enDesc)
  assert.match(await page.textContent('#copy'), /Copied|Select & copy|Copy/)

  // Chunked download integrity failure, retry, locale repaint, and verified downloads
  const saves = []
  page.on('download', d => saves.push(d))
  await page.click('#download-android')
  await page.waitForSelector('#download-android:enabled')
  assert.equal(androidFailures, 3)
  assert.equal(saves.length, 0)
  assert.match(await page.textContent('#status-android'), /retry/)
  await page.click('#language')
  assert.match(await page.textContent('#status-android'), /重试/)
  await page.click('#language')

  androidMode = 'correct'
  const [androidSaved] = await Promise.all([page.waitForEvent('download'), page.click('#download-android')])
  assert.equal(digest(readFileSync(await androidSaved.path())), androidFixture.sha256)
  assert.match(await page.textContent('#status-android'), /SHA-256 verified/)

  const [macosSaved] = await Promise.all([page.waitForEvent('download'), page.click('#download-macos')])
  assert.equal(macosSaved.suggestedFilename(), macosFixture.filename)
  assert.equal(digest(readFileSync(await macosSaved.path())), macosFixture.sha256)
  assert.match(await page.textContent('#status-macos'), /SHA-256 verified/)

  const [windowsSaved] = await Promise.all([page.waitForEvent('download'), page.click('#download-windows')])
  assert.equal(windowsSaved.suggestedFilename(), windowsFixture.filename)
  assert.equal(digest(readFileSync(await windowsSaved.path())), windowsFixture.sha256)
  assert.match(await page.textContent('#status-windows'), /SHA-256 verified/)

  // Interactive canvas drawing, preset switch, and undo
  await page.setViewportSize({ width: 1280, height: 860 })
  await page.locator('#demo-canvas').scrollIntoViewIfNeeded()
  const readoutBefore = await page.textContent('#sandbox-readout')
  const matchBefore = Number((readoutBefore || '').match(/\d+/)?.[0] || 0)
  const canvasBox = await page.locator('#demo-canvas').boundingBox()
  assert(canvasBox && canvasBox.width > 100 && canvasBox.height > 100)
  await page.mouse.move(canvasBox.x + 80, canvasBox.y + 80)
  await page.mouse.down()
  await page.mouse.move(canvasBox.x + 180, canvasBox.y + 120, { steps: 6 })
  await page.mouse.move(canvasBox.x + 260, canvasBox.y + 90, { steps: 6 })
  await page.mouse.up()
  const readoutAfter = await page.textContent('#sandbox-readout')
  const matchAfter = Number((readoutAfter || '').match(/\d+/)?.[0] || 0)
  assert.equal(matchAfter, matchBefore + 1, 'Expected stroke count to increment after drawing')

  await page.click('#sandbox-undo')
  const readoutUndo = await page.textContent('#sandbox-readout')
  assert.equal(Number((readoutUndo || '').match(/\d+/)?.[0] || 0), matchBefore)

  await page.click('[data-preset="highlighter"]')
  assert.match(await page.textContent('#sandbox-readout'), /Highlight/)

  // Topic filtering, keyword search, empty state, deep link & mobile menu
  await page.setViewportSize({ width: 390, height: 844 })
  for (const topic of ['ink', 'gestures', 'tools', 'export', 'shortcuts']) {
    await page.click('[data-topic=' + topic + ']')
    assert.deepEqual(
      await panels.evaluateAll(nodes => [...new Set(nodes.filter(n => !n.hidden).map(n => n.dataset.group))]),
      [topic]
    )
  }
  for (const [query, id] of [['压感', 'ink'], ['套索', 'tools'], ['SVG', 'export'], ['Space', 'shortcuts']]) {
    await page.fill('#find-feature', query)
    assert(await page.isVisible('#feature-' + id + ' dd:visible'), 'Missing search hit for ' + query)
  }
  await page.fill('#find-feature', 'no_such_entry_xyz')
  assert(await page.isVisible('#no-results'))
  await page.click('[data-topic=all]')
  assert.equal(await page.locator('#features details:visible').count(), 6)

  await page.goto(base + '#feature-export', { waitUntil: 'networkidle' })
  await page.waitForSelector('#feature-export[open]')

  await page.click('#menu')
  assert.equal(await page.getAttribute('#menu', 'aria-expanded'), 'true')
  await page.click('nav a[href="#setup"]')
  assert.equal(await page.getAttribute('#menu', 'aria-expanded'), 'false')

  // Privacy page cross-page theme + language persistence & layout checks
  await page.click('#language')
  assert.equal(await page.getAttribute('html', 'lang'), 'zh')
  await page.click('a[href="privacy.html"]')
  await page.waitForURL('**/privacy.html', { waitUntil: 'domcontentloaded' })
  assert.equal(await page.getAttribute('html', 'lang'), 'zh')
  assert.equal(await page.getAttribute('html', 'data-theme'), toggledTheme)

  for (const width of [320, 1280]) {
    await page.setViewportSize({ width, height: 850 })
    const pIssues = await page.evaluate(() => {
      const probs = []
      if (document.documentElement.scrollWidth > innerWidth) probs.push('privacy overflow')
      for (const el of document.querySelectorAll('a,button,summary,input')) {
        const r = el.getBoundingClientRect()
        if (r.width && (r.width < 44 || r.height < 44)) probs.push(el.outerHTML.slice(0, 80))
      }
      const mainStyle = getComputedStyle(document.querySelector('main'))
      if (parseFloat(mainStyle.paddingLeft) < 16) probs.push('missing horizontal padding: ' + mainStyle.paddingLeft)
      return probs
    })
    assert.deepEqual(pIssues, [], 'privacy ' + width + ' ' + JSON.stringify(pIssues))
  }

  // ?lang=zh direct entry
  await page.goto(base + '?lang=zh', { waitUntil: 'networkidle' })
  assert.equal(await page.getAttribute('html', 'lang'), 'zh')

  assert.deepEqual(errors, [])
  console.log('OK: 16 layouts, theme & lang persistence, 6 groups / 24 bilingual entries, live canvas draw+undo+preset, bilingual release notes, chunked SHA-256 retry+verify (Android, macOS & Windows), filters, search, deep link, menu, privacy page, ?lang=zh')
}

;(async () => {
  const browser = await chromium.launch(process.env.CHROME_PATH ? { executablePath: process.env.CHROME_PATH } : undefined)
  try { await test(browser) } finally { await browser.close() }
})()
