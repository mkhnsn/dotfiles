---
paths:
  - "**/*.{tsx,jsx,vue,svelte,css,scss,html}"
---

# Frontend

- Icons come from `lucide-react` (or the project's icon library), never hand-drawn or inline SVG. Prefer icons over text for repeated row actions, with accessible names and tooltips.
- Every async action shows feedback right away: disabled with a spinner while running, then a success or error state; long operations show progress. "Nothing visibly happened" is a bug.
- Support light and dark themes, with consistent spacing.
- UI text follows the `unst:ui-copy` skill. Slide decks follow `unst:deck-copy` instead.
- Mark every form field for browsers and password managers (1Password, LastPass, Bitwarden, Dashlane). Credential and contact fields get the right `autocomplete` token (`username`, `email`, `current-password`, `new-password`, `one-time-code`) and a matching `type`. Every other field (search, barcode, names, notes, settings, someone else's email in an invite) gets `autoComplete="off"` plus `data-1p-ignore`, `data-lpignore="true"`, `data-bwignore` and `data-form-type="other"`, because the managers ignore `autoComplete="off"`. `@unstable-studios/ui` `Input` and `Textarea` add those four attributes for `autoComplete="off"`; bare `<input>`/`<textarea>` elements need them by hand. API keys and tokens for other services stay fillable: no `autoComplete="off"`, since people keep them in their password manager. To remove one of the four attributes, pass it as `undefined`; `false` still renders it.
