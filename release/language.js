function detectLanguage() {
  try {
    const param = new URLSearchParams(location.search).get('lang')?.toLowerCase()
    if (param === 'zh' || param?.startsWith('zh-')) return 'zh'
    if (param === 'en' || param?.startsWith('en-')) return 'en'
    const saved = localStorage.getItem('board17-lang')
    if (saved === 'zh' || saved === 'en') return saved
  } catch {}
  const list = Array.isArray(navigator.languages) && navigator.languages.length
    ? navigator.languages
    : [navigator.language || 'en']
  for (const entry of list) {
    const code = String(entry).toLowerCase()
    if (code.startsWith('zh')) return 'zh'
    if (code.startsWith('en')) return 'en'
  }
  return 'en'
}

function detectTheme() {
  try {
    const saved = localStorage.getItem('board17-theme')
    if (saved === 'light' || saved === 'dark') return saved
  } catch {}
  return window.matchMedia?.('(prefers-color-scheme: dark)').matches ? 'dark' : 'light'
}

let language = detectLanguage()
let theme = detectTheme()
document.documentElement.lang = language
document.documentElement.dataset.theme = theme

const localize = (en, zh) => (language === 'zh' ? zh : en)

document.addEventListener('DOMContentLoaded', () => {
  const enTitle = document.title
  const descMeta = document.querySelector('meta[name="description"]')
  const enDesc = descMeta?.getAttribute('content') || ''
  const zhDesc = descMeta?.getAttribute('data-zh') || ''

  function applyTheme(nextTheme) {
    theme = nextTheme
    document.documentElement.dataset.theme = theme
    const themeBtn = document.querySelector('#theme')
    if (themeBtn) {
      themeBtn.setAttribute('aria-pressed', String(theme === 'dark'))
      const label = theme === 'dark'
        ? localize('Switch to light theme', '切换为浅色主题')
        : localize('Switch to dark theme', '切换为深色主题')
      themeBtn.setAttribute('aria-label', label)
      themeBtn.title = label
    }
    document.dispatchEvent(new CustomEvent('themechange', { detail: { theme } }))
  }

  function applyLocale() {
    document.documentElement.lang = language
    const zhTitle = document.documentElement.getAttribute('data-title-zh')
    const h1Zh = document.querySelector('h1 [lang="zh"]')?.innerText?.replace(/\s*\n\s*/g, ' ').trim()
    document.title = localize(
      enTitle,
      zhTitle || (h1Zh ? `${h1Zh} · 17board` : enTitle)
    )
    if (descMeta && zhDesc) {
      descMeta.setAttribute('content', localize(enDesc, zhDesc))
    }
    const langBtn = document.querySelector('#language')
    if (langBtn) {
      const label = localize('Switch to Chinese (中文)', 'Switch to English')
      langBtn.setAttribute('aria-label', label)
      langBtn.title = label
    }
    applyTheme(theme)
    document.dispatchEvent(new Event('locale'))
  }

  const langBtn = document.querySelector('#language')
  if (langBtn) {
    langBtn.onclick = () => {
      language = localize('zh', 'en')
      try { localStorage.setItem('board17-lang', language) } catch {}
      try {
        const url = new URL(location.href)
        if (url.searchParams.has('lang')) {
          url.searchParams.set('lang', language)
          history.replaceState(null, '', url.toString())
        }
      } catch {}
      applyLocale()
    }
  }

  const themeBtn = document.querySelector('#theme')
  if (themeBtn) {
    themeBtn.onclick = () => {
      const next = theme === 'dark' ? 'light' : 'dark'
      try { localStorage.setItem('board17-theme', next) } catch {}
      applyTheme(next)
    }
  }

  const media = window.matchMedia?.('(prefers-color-scheme: dark)')
  media?.addEventListener?.('change', e => {
    try {
      const saved = localStorage.getItem('board17-theme')
      if (saved === 'light' || saved === 'dark') return
    } catch {}
    applyTheme(e.matches ? 'dark' : 'light')
  })

  applyLocale()
})
