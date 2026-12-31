---
paths:
  - "**/*.{tsx,jsx,vue,svelte,css,scss,html}"
---

# Frontend

- Icons come from `lucide-react` (or the project's icon library), never hand-drawn or inline SVG. Prefer icons over text for repeated row actions, with accessible names and tooltips.
- Every async action shows feedback right away: disabled with a spinner while running, then a success or error state; long operations show progress. "Nothing visibly happened" is a bug.
- Support light and dark themes, with consistent spacing.
- A control that can't run until the person changes something says what turns it back on, on or beside itself, never in a paragraph that collects several controls' reasons. Wording and where each goes: `unst:ui-copy`, Dimmed controls. A button that is busy with its own action is not this: it stays `disabled` with a spinner.
- Such a button takes `aria-disabled="true"` in place of `disabled`, so it keeps its place in the tab order. A press shows the reason and does nothing else (`preventDefault` inside a form). The UI kit's `Tooltip` shows the reason on hover and keyboard focus and sets `aria-describedby` itself; `title` alone never shows for the keyboard. The kit `Button` dims only on `disabled`, so add `aria-disabled:opacity-50 aria-disabled:cursor-not-allowed`. A field or select keeps `disabled`, since `aria-disabled` doesn't stop typing, with one help line beside it.
- UI text follows the `unst:ui-copy` skill. Slide decks follow `unst:deck-copy` instead.
- Credential and contact fields get the right `autocomplete` token and `type` (e.g. `username`, `email`, `current-password`, `new-password`, `one-time-code`, `name`, `tel`, address tokens). API keys and tokens for other services are `type="password"` with no `autocomplete` override, so password managers can fill them.
- Every other field (search, barcode, names of things, notes, settings, someone else's email) gets `autocomplete="off"` plus `data-1p-ignore`, `data-lpignore="true"`, `data-bwignore` and `data-form-type="other"`: password managers ignore `autocomplete="off"` alone. Bitwarden honors its attribute only when the user turns on its setting.
- `@unstable-studios/ui` `Input` and `Textarea` add the four attributes when `autoComplete="off"`; bare elements need them by hand. In React, remove one by passing `undefined`: `false` still renders it.
