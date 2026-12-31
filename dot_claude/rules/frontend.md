---
paths:
  - "**/*.{tsx,jsx,vue,svelte,css,scss,html}"
---

# Frontend

- Icons come from `lucide-react` (or the project's icon library), never hand-drawn or inline SVG. Prefer icons over text for repeated row actions, with accessible names and tooltips.
- Every async action shows feedback right away: disabled with a spinner while running, then a success or error state; long operations show progress. "Nothing visibly happened" is a bug.
- Support light and dark themes, with consistent spacing.
- A dimmed control says why on itself, never in a paragraph that collects several controls' reasons. Dim it with `aria-disabled` and a click handler that does nothing, not `disabled`, so it keeps its place in the tab order. Show the reason with the UI kit's `Tooltip` on hover and on keyboard focus, and point `aria-describedby` at the same text; `title` alone never shows for the keyboard. A control with room beside it (a switch, a field) takes one help line there. Wording and where each reason goes: `unst:ui-copy`, Dimmed controls.
- UI text follows the `unst:ui-copy` skill. Slide decks follow `unst:deck-copy` instead.
- Credential and contact fields get the right `autocomplete` token and `type` (e.g. `username`, `email`, `current-password`, `new-password`, `one-time-code`, `name`, `tel`, address tokens). API keys and tokens for other services are `type="password"` with no `autocomplete` override, so password managers can fill them.
- Every other field (search, barcode, names of things, notes, settings, someone else's email) gets `autocomplete="off"` plus `data-1p-ignore`, `data-lpignore="true"`, `data-bwignore` and `data-form-type="other"`: password managers ignore `autocomplete="off"` alone. Bitwarden honors its attribute only when the user turns on its setting.
- `@unstable-studios/ui` `Input` and `Textarea` add the four attributes when `autoComplete="off"`; bare elements need them by hand. In React, remove one by passing `undefined`: `false` still renders it.
