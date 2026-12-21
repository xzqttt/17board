# 17board Release Site Design System

Aligned 1:1 with the 17board app canvas and frosted-chrome design tokens (`lib/ui/theme/board_theme.dart`).

## Color Tokens

### Light Theme (Apple Paper)
- Canvas Background: `#FBFBFD`
- Surface / Card: `#FFFFFF`
- Chrome / Subtle Band: `#F3F5F8`
- Interactive Muted: `#E7EAEF`
- Primary Ink / Foreground: `#1C1C1E`
- Secondary Foreground: `#5C5C62`
- Muted Foreground: `#6E6E73`
- Primary Accent Blue: `#0A84FF`
- Border / Dot Grid: `#D8DCE3`
- Semantic Danger: `#FF3B30`
- Semantic Ready / Local-First: `#1F9D45`

### Dark Theme (Obsidian Studio)
- Canvas Background: `#141518`
- Chrome / Deep Band: `#0E0F12`
- Surface / Card: `#1B1D22`
- Interactive Muted: `#22252B`
- Primary Ink / Foreground: `#F5F5F7`
- Secondary Foreground: `#A1A1A8`
- Muted Foreground: `#8A8A92`
- Primary Accent Blue: `#409CFF`
- Border / Dot Grid: `#2C2F36`
- Semantic Danger: `#FF5A52`
- Semantic Ready / Local-First: `#36964B`

## Visual Language & Ergonomics
- **Calm Dot-Grid Architecture**: Subtle 24px dot-grid mirrors the default 17board whiteboard paper, paired with hairline 1px borders, frosted floating pills, and a clean tablet showcase frame.
- **Live Interactive Sandbox**: Inline `<canvas>` implements the same midpoint quadratic Bézier variable-width ink model (EMA streamline, pressure/velocity dynamics, tapers, multiply highlighter, and eraser).
- **Bilingual Architecture**: Full English (`en`) and Simplified Chinese (`zh`) parity via `?lang=`, `localStorage['board17-lang']`, `navigator.languages`, stateful dynamic controls (`#copy`, `#status`, sandbox readout), and synchronized `<title>` / `<meta name="description">`.
- **Theme Persistence**: Explicit `#theme` toggle persisted across `index.html` and `privacy.html` via `html[data-theme]` and `localStorage['board17-theme']`, honoring OS `prefers-color-scheme` when unset.
- **Touch Accessibility**: Every interactive target (`a`, `button`, `summary`, `input`) enforces `>= 44×44` px minimum hit area across viewports `320px..1440px` with zero horizontal overflow.
