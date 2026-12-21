// Serve release/ on localhost:18783 and set PLAYWRIGHT_DIR + CHROME_PATH.
const assert = require('node:assert/strict')
const { chromium } = require(process.env.PLAYWRIGHT_DIR || 'playwright-core')
const data = require('../release/manifest.json')
const base = process.argv[2] || 'http://127.0.0.1:18783/'

async function test(browser) {
  const page = await browser.newPage({ locale: 'en', acceptDownloads: true })
  const errors = []
  page.on('pageerror', e => errors.push(e.message))

  await page.goto(base, { waitUntil: 'networkidle' })
  const panels = page.locator('#features details')
  assert.equal(await panels.count(), 6)
  assert.equal(await page.locator('#features dt').count(), 24)
  assert.equal(await page.locator('#release-notes').isVisible(), true)
  assert.equal(await page.locator('#hash-android').isVisible(), true)
  assert.equal(await page.locator('#hash-macos').isVisible(), true)

  const androidSha = await page.textContent('#hash-android code')
  assert.equal(androidSha.trim(), data.platforms.android.sha256)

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

  // Download hint updates & repaints cleanly on locale change
  await page.click('#download-android')
  assert.match(await page.textContent('#status'), /herdr-files/)
  await page.click('#language')
  assert.match(await page.textContent('#status'), /体验包已就绪/)
  await page.click('#language')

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
  console.log('OK: 16 layouts, theme & lang persistence, 6 groups / 24 bilingual entries, live canvas draw+undo+preset, release notes, SHA-256, filters, search, deep link, menu, privacy page, ?lang=zh')
}

;(async () => {
  const browser = await chromium.launch(process.env.CHROME_PATH ? { executablePath: process.env.CHROME_PATH } : undefined)
  try { await test(browser) } finally { await browser.close() }
})()
