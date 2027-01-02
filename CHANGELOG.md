# Changelog

## Unreleased

- When a swap redraws a whole sortable table in place with new values, its
  columns now fit the new text as they do on a fresh page. Previously, longer
  numbers could break across lines at the old widths. Opening details,
  filtering and updating individual rows still keep the columns steady.
- An input set just before its page or app is drawn again keeps its value, both
  one the reader changed and one a mutation's `set_inputs` or `open_tab` set. The
  new page takes its inputs from the page address, which was written only after
  every running refresh of controls. A redraw that answered earlier showed the
  defaults, and could remove values the address already had.

## 0.1.363

- With `log=true`, `format_interval`, `interval_cell` and `IntervalEstimate`
  now accept finite positive bounds even when their ratio overflows
  `Float64`. The browser's `htmxoFormatInterval` also respects `width_digits`
  for these intervals instead of always showing one significant digit.

## 0.1.362

- When a form edit removes a selected option, custom controls, `@help` and
  computed field defaults now read the same recovered choice the form shows.
  Previously the form could lose its help text, show a blank field or refuse
  the whole redraw.
  Direct submissions still reject unavailable choices.

## 0.1.361

- `Records` cards follow their defaults until the reader edits them, as inputs
  outside a list do. With presets or field defaults computed from another input
  (`presets=scenario_presets(fit)`), changing that input now updates every value
  the reader left alone. All cards used to keep the old values and send them as
  the reader's own. A card's default is its preset's value, then the field's own
  default. A list with constant presets and defaults is drawn and sent as before.
- `@resets` on a field of a preset card returns it to that preset's value. It
  used to take the field's own default, which lost what told the cards apart.
- Requests and page addresses name the preset a card starts from as
  `name.<i>.__preset=<n>`. Links without it mean what they did.
- Redrawn generated form controls (`__htmxo_form`) settle synchronously
  (`settle:0s`) instead of waiting for htmx's 20 ms default settle delay, so an
  input changed immediately after a controls redraw still triggers dependent
  control and own-field `@help` refreshes instead of leaving stale controls
  beside the new result.

## 0.1.360

- An app declares its own progress words once, as `__progress_texts__` on its
  root struct: what Treebars' `treebar_texts(…)` returns, or a tuple of those with
  one per language. The innermost declaration on a route's mount chain wins and
  `nothing` keeps the enclosing one, as for `__progress_pause__`. Any other value
  fails the route with an error that names the struct. The new
  `HTMXObjects.page_progress_texts()` returns the value in force, also in a worker
  process. Progress trees, `:auto` pollers and live boards use the words with
  Treebars 0.1.23 or newer; an older one keeps its built-in words.

## 0.1.359

- **Breaking:** the control of a `String` input shows a long value whole. It is a
  `<textarea class="htmxo-line">` as high as an `<input>` that grows as its value
  wraps, where an `<input>` cut the value off. The value stays one line: Enter
  applies it and submits the form as before, and a pasted line break becomes a
  space. A selector, test or script that looks for `input[name=regimen]` must look
  for `[name=regimen]`. A `semantic_control` method that returns `linput(…)` keeps
  a plain field for one input.
- `__show_refusal_details__ = false` on an app's root shows a refusal (a
  `CallerFault`, or a missing or rejected submitted value) as its title and
  message only, without the error id and without the progress of the slow
  operation it stopped. The id stays in the log and in `X-HTMXO-Error-Id`. Server
  faults, and apps without the setting, show both as before.
- The help texts a `Records` list's cards share stand above the first card, not
  under the last one.
- A `tabset` with a `sidebar`, and so every `semantic_app(…; presentation=:tabs)`
  page with one, has a link after its tabs that takes a keyboard reader past the
  sidebar's controls to the open panel. It shows only when the keyboard reaches
  it: "Skip to the view", German "Zur Ansicht springen". `skip_link="…"` changes
  the text and `skip_link=false` leaves it out. `semantic_app` passes a custom
  layout `parts.skip_link`.
- A zero in a compact interval or range takes no unit, and the other numbers keep
  theirs: `0 (-20k to 0)`, where `format_interval`, tables and
  `htmxoFormatInterval` wrote `0k (-20 to 0k)`.

## 0.1.358

- An `outerHTML` or outer `morph` target whose slow `:auto` route answers a
  progress poller keeps its `id` on the poller wrapper until the answer lands,
  instead of disappearing from the document while polling and making a second
  request aimed at `#id` fail with `htmx:targetError`. Older replacing answers
  and superseded pollers no longer overwrite a newer request's result, and a
  request whose `#id` target was replaced in flight re-resolves `#id` to the
  live element.

## 0.1.357

- A route parameter may be named `fetch`, `retry_failed` or `force`, like an option
  of DynamicObjects' reads. One named `retry_failed` always reached its route as the
  default, and one named `fetch` answered with an error. A blocking
  `dispatch(…; parent)` of a route with a `force` parameter shows its progress in
  the caller's tree while it runs, not only once it has finished.
  Requires DynamicObjects 0.5.91 or later (`31e493c`).
- A `CallerFault` that names an input once again shows its message beside
  that field and keeps the previous result visible, marked as stale.
  Since 0.1.355 the error could replace the result and leave the field
  unmarked, including fields in `Records` cards.
- A slow route with a parameter named `force` or `retry_failed` runs once per
  request. Every poll of its page started it again, so a failure never reached
  the page, and with `force` the later runs got the parameter's default. A
  blocking `dispatch(…; parent)` of a route with a `force` parameter passes it on
  too.
- A `@get` route that shares its name with a `@fresh` route of another verb answers
  again. Every request for it failed before its body ran.

## 0.1.356

- On a retained root, requests for `@include item(k) = Item(k)` now share
  the child's context-independent work from the first read of each key,
  even while the work is in flight. This requires a direct constructor with
  context-independent inputs. Each view keeps its own parent, request and
  mount prefix.
  Requires DynamicObjects 0.5.90 or later (`7c61da6`).

## 0.1.355

- `set_inputs(…)` in a mutation's answer sets the inputs of the app the answer lands in.
  On a page of several `semantic_app(…; presentation=:tabs)` apps with an input of the
  same name, an answer in the second app changed the first one instead. An answer in the
  first app fixed the other's computed default at the value it showed.
- **Behaviour change** on a page of several apps: an app without the named input no longer
  sets it in another one. An answer that lands outside every app sets an input that only one
  app has. One that several have is left alone, with a warning in the browser's console.
- `open_tab(…; inputs…)` finds the inputs of a `layout` that draws the sidebar beside its
  tabset, also where the page shows several apps. The tab stayed closed.
- `set_inputs(…)` and `open_tab(…; inputs…)` keep a value the controls already offer when
  the refresh of the controls after the mutation takes a while. That refresh was asked with
  the earlier values and drew them again, so the new ones were lost, also on a page of one
  app. The page now sets them once the refresh has arrived.

## 0.1.354

- `prewarm_routes!` and `prewarm_workload!` fill parameters of enclosing
  `@include`s with samples of their declared types. For example, an `index()`
  under `@include doc(id::String)` receives `/doc/prewarm` instead of the
  literal `/doc/{id}`. `reflect` and `select_routes` list these parameters in
  URL order with `source=:path` and `inherited=true`. The handler's own
  positional arguments have `inherited=false`.

## 0.1.353

- `htmxoReveal(target, { within })` looks for the target in one element only: an
  element or a selector, such as `'#issues'` for the table of that id. A key another
  table has too, or has instead, no longer opens that table's row. It returns `null`
  when `within` does not hold the target or names no element. A key names a row of
  the tables in `within` themselves, not of a table inside one of their details, and
  finds a row in a `data-htmxo-instance` place too.
- `htmxoReveal` reaches a row in a group whose rows load on demand
  (`group_rows_url`), as a `#<key>` link does; it returned `null`. For such a row it
  returns a promise: the groups load, and it resolves with the opened row, or with
  `null` when a load fails. Every other call returns the element or `null` at once, as
  before, so `await htmxoReveal(…)` covers both. A reader who scrolls, clicks or types
  while the rows load is not scrolled away.
- A `#<key>` link, and `htmxoReveal`, reach a row whose on-demand group is inside
  another on-demand group. Only the outer group loaded, and the row never appeared.
- `htmxoReveal` opens a row's own detail when another table's row has the same id. It
  left the detail closed.

## 0.1.352

- `SemanticCode(language, text; first_line=41, mark=42:43)` numbers the lines of a
  source text from `first_line` and marks a line or an inclusive range, both counted
  as in the source. Either keyword numbers the block; `first_line` is then 1 unless
  given. The numbers and marks stand beside the `<code>`, so they hold when PrismJS
  highlights the code late or after a swap, and a copied selection leaves the numbers
  out. The first marked line is `[data-htmxo-mark]` for a script and, in a block with
  an `anchor`, has the address `#<anchor>-L<line>`. Markdown, plain text and HXML say
  `Lines 41–43, marked 42–43:` before the unnumbered code; `texts=semantic_texts(:de)`
  says it in German. A `first_line` below 1, an empty range and a mark outside the
  lines shown throw an `ArgumentError`. It replaces a line-number plugin for PrismJS.
- `semantic_texts` has three more texts for that: `line`, `lines` and `marked`.
  Code that calls the `SemanticTexts` constructor itself passes them too.
- `SemanticCode(nothing, text)` is text in no language: no class, no highlighting and a
  bare Markdown fence. `SemanticCode("", text)` means the same. It wrote the class
  `language-`, for which the page loaded PrismJS to no effect.
- `--htmxo-code-mark` and `--htmxo-code-mark-edge` set the background of a marked line
  and the bar at its side.

## 0.1.351

- `relay_request` and `ServiceFront` keep the `Upgrade` header of a 426 answer, which
  names the protocol the client has to ask for. They send `Connection: Upgrade` with it,
  as the standard asks, also when the server behind left that out. The header was dropped
  as one of a single connection. Every other answer still loses it.
- They no longer pass on a 101 (Switching Protocols) that the server behind gives to an
  ordinary request. The client was told that its connection had changed protocol, and
  then nothing followed. It is now the answer for a server that gave none: `on_failure(err,
  true)` or a 502 from `relay_request`, the front's own refusal from `ServiceFront`. The
  connection to the server behind is closed. WebSockets are relayed as before.

## 0.1.350

- New `text_response(status, body; headers=())`: a plain-text answer with the given
  status, for the result a script reads with `curl` or the refusal of a raw handler,
  a middleware or an `__error__` hook. It carries
  `Content-Type: text/plain; charset=utf-8` and the size of the text in bytes as
  `Content-Length`, so a client that receives less knows that the answer was cut
  off. `headers` adds others. An `ArgumentError` refuses `Content-Type`,
  `Content-Length` and `Transfer-Encoding` among them, and a status whose answers
  have no body (1xx, 204, 304). It replaces a hand-written
  `HTTP.Response(status, ["Content-Type" => "text/plain; charset=utf-8"], text)`.
- The package's own plain-text answers use it: `redirect_to`, the refusals of a
  service, a service front, a relay and a WebSocket route, and the bare 500. They
  now all carry their length before `serve` sends them, for example in the answer
  `dispatch` returns.
- `FileResponse(...; headers="Cache-Control" => "no-store")`: a single pair is one
  header. It was taken apart into letters and sent as the headers `C: a` and `n: o`.

## 0.1.349

- An out-of-band pair `content => id` in a route's value (the value itself, or an
  element of a returned array) reads well in every answer, so a route needs no flag
  of its own for the answers that cannot swap:
  - A full page shows the content in place, as the element with that id. It showed
    the source text of a Julia object.
  - Markdown (`?plain`, `to_markdown_string`) reads the content. It printed the pair.
  - An htmx answer that brings a mount's own `__page__` with it, because the request
    comes from outside the mount, wraps the other content and still swaps the pair
    out of band. The pair was wrapped too, so nothing was swapped and the page could
    get a second element with the id.
  - A route slower than the grace period (0.25 s) swaps its pairs out of band when
    its poll ends, as a quick one does. On a page that is still loading they appear
    in place.

  A pair such as `"rows" => 3`, whose second half is no text and whose first is no
  markup, is data: a page and Markdown show both halves, as before.

## 0.1.348

- What a failing route sent ahead (`send_ahead(content)`) reaches the page however
  soon the route fails. The error answer of an htmx request now carries the parts
  the page does not have. They were lost when the route failed within the grace
  period (0.25 s), when it ran without a poller (`@direct`), and, on a page without
  the operation stream (`serve(; operation_stream=false)`), when it sent them just
  before it failed. So `send_ahead(master_detail_table(...; update_rows=key))`
  before `rethrow()` changes the row's cells for a quick failure too. The function
  form, `send_ahead(() -> ...)`, still builds nothing while no poller runs.
- An `hx-swap-oob` element in the same answer as a row update (`update_rows`) reaches
  its target when the update replaced the row that asked. htmx looked for the target
  from the button that was gone, and dropped the element.
- A row sent ahead while a poller stands in for that row, in a table whose rows are
  not marked `data-htmxo-live`, replaces the row's detail and keeps it open. The old
  detail used to stay beside the new one.

- The side-by-side dialog of a documentation page's comparison
  (`vitepress_theme_install(…; parts=:comparison)`) opens in the middle of the
  window. It stood in the top left corner on every VitePress site, whose base
  styles set each element's margin to 0. A site gets the fix when it installs the
  files again.

- A request that waits for its whole answer (curl, a Markdown read, a form post
  without htmx) uses less CPU. Since 0.1.326 each one woke every thread of the
  server several times, for nothing, and since 0.1.325 so did each slow page. Now
  one thread is woken for the route's body, and the others only if it is busy.
  What remains before Julia 1.13 is that Julia itself wakes every thread each time
  a body resumes after waiting, as one does for every piece of a program's output.

## 0.1.347

- The address of a progress poll (`…?__htmxo_poll=1&__htmxo_operation=…`), copied
  from a log and opened as a page, shows the result after one run of its route.
  The page's loading content kept the old address and added a second token; two
  tokens name no operation, so every poll started the route again and the result
  never came. The address of a page's loading content had the same fault.

## 0.1.346

- A static export of a page whose result computes in the browser (`@browser`)
  no longer fails because the result's text uses a glossary term. Since 0.1.335
  the linked term's id came from the address of the view, so each value of a
  choice input read as a change of the view: with more than 64 combinations the
  export answered 500 ("would need … views"), with fewer the page held a view
  per combination that nothing needed. The ids of an export made inside another
  one now continue the outer one's, as those of any other answer inside it did.
  An unchanged page still exports to the same file.

## 0.1.345

- `final_answer` follows a slow fragment to its end when the caller's headers name
  `HX-Request` right before `Accept`. It then sent `HX-Request` twice in a row,
  which HTTP.jl joins into `true,true`; the server no longer took the polls for
  HTMX requests, ran the route again for each of them, and `final_answer` ended
  with its time limit.

- The documentation of `relay_request` and `ServiceFront` names where a leaving
  reader is not noticed while the other server is silent: on Windows, and for a
  client connected by TLS. There the connection to that server closes only once it
  sends something more. The entries for 0.1.337 promised it everywhere.

## 0.1.344

- A slow submission (or `@fresh` read) that fails no longer keeps a spinner. The
  "Progress" box below its error said "Starting..." for good when the route has
  no docstring, as if the run were still going. The operation's progress tree now
  ends when its computation returns or throws, for `@queued` routes too, so the
  box shows the steps that ran and the one that failed. A caller's tree
  (`dispatch(…; parent)`) also sees the operation end.

## 0.1.343

- A stream route (`@sse`, `@ws`) runs its body for every connection, as the
  mutation routes do. On a root kept across requests (every `semantic_app`, or
  `RootProvider(; retention=...)`) the body's function was kept per argument list
  like a page's value, unless the body read the request. The function holds the
  app, so the whole app was measured before the stream started, and from 1 MiB on
  the server also tried to save it to disk, which failed with `Automatic
  materialization persistence failed` and `cannot serialize a running Task`. A
  `@get` route of the same name is still memoized.

## 0.1.342

- An answer's `HX-Trigger` (`hx_response(…; trigger=…)`) raises its events at the
  element that sent the request also when the route is slow and the answer comes
  through the progress polls. They were raised at the poller, which stands at the
  swap target: a form in a `dialog_box`, or in a page that `hx_link(url;
  dialog=true)` opened, stayed open after a slow save whose answer carried
  `htmxo:dialog-close`. A listener on the form, such as `hx-on:saved`, missed the
  event too.

## 0.1.341

- `GitRepo`'s `versions()` no longer answers now and then that a file has no
  history. On Julia 1.10 it could look at the output of `git log` before that had
  arrived, when another task kept the thread busy. `pdf_report(…; url_map)` read
  the report's link targets the same way and could miss them all.

- `versions()` throws the error of a repository whose HEAD cannot be read. It
  returned an empty list, as for a repository without a commit.

## 0.1.340

- A table row whose own action fails stays on the page. The request of a control
  with `hx_target="closest tr"` that threw used to replace the row with the
  error article, and the row was gone until the page was loaded again. The error
  now shows in a row of its own below the row's detail, with its id, until the
  row's next request. This holds for a row marked live
  (`data_htmxo_live=""`), which already kept its cells while the action ran, for
  any other row, for an error that comes at once and for one that comes after a
  progress poller. An `__error__` hook that answers with a `tr` still replaces
  the row. A route that sends its row ahead (`send_ahead`) before it throws keeps
  the row it sent.

## 0.1.339

- A docstring left at the end of an `@htmx` body, with no declaration after it,
  is reported with its file and line, as DynamicObjects 0.5.85 does for a
  `@dynamicstruct`. In a struct with a route argument whose default is an
  expression, or with a `Records` input, its text disappeared silently.

- The stack trace of a failing argument default names the route's line. It named
  the struct's last one.

- HTMXObjects needs DynamicObjects 0.5.85 or later.

## 0.1.338

- A slow result of a tabs page arrives also when its progress polls take longer
  than 200 ms to be answered, as over a slow connection or through a proxy. While
  the progress stood in the result's place (a first answer, or after
  `progress_after` seconds), each poll cancelled the one before it: the page
  polled on forever and never showed the result. It also cancelled the request
  for the new result when an input changed. A slow answer inside any other
  element with `hx-sync="this:replace"` had the same fault.

## 0.1.337

- New `hx_link(url; dialog=true)` opens a link's page in a modal box over the
  current one, titled with the link's text (`dialog="Edit invoice"`: with
  another). New `dialog_box(title, body...; id)` is such a box for content the
  page already has; a button opens it with `data-htmxo-dialog-open="<id>"`.
  Escape and the close button close a box, Tab stays inside it, and the focus
  goes back to where it was. The answer to a form in it closes it with
  `hx_response(…; trigger="htmxo:dialog-close")`. `htmx` pages carry the runtime
  (`dialog_script`, `dialog_styles`).

- A row update (`update_rows`, `update_groups`) keeps what is inside a replaced
  detail as the reader left it: the open and closed rows of its tables, also in a
  detail that loads again, and the caret or selection of a text field. An
  element marked `hx-preserve` that waits for an answer no longer asks for the
  same twice.

- A table that refreshes itself with row updates can leave its unchanged rows
  alone: rows carry `data-htmxo-digest`, and one whose digest is the page's keeps
  its element with all that is in it. New `content_digest(parts...)` writes such a
  digest.

- `htmx(...; idiomorph_version="0.8.0")` loads idiomorph, from the CDN or with
  the other stored libraries, and enables `morph` swaps on the page. With it come
  common rules (`morph_rules_script`): such a swap keeps the sections and table
  details the reader opened and the text being typed. `data_htmxo_morph="server"`
  lets an answer decide for itself. Off by default.

- `alternate_button(label, alternate; vals)`: a button with a second action, taken
  with Ctrl/Cmd-click, Ctrl/Cmd+Enter or a long press. It shows the second label
  while the key or the press is held and sends `vals` with that request only.
  `data-htmxo-alternate` gives any other element the same.
  `BrowserChecks.mouse_click` takes `modifiers` and `hold`.

- `HTMXObjects.CompileTraces` makes the parts public with which a replaced service
  compiles its methods ahead: `trace_closures`, `translate_trace` and
  `compile_statement`, for a server that starts its replacements itself. The list
  of a replaced service also keeps methods with a character or a small number in
  a type, such as those that write a date.

- New `relay_request(req, origin; target, headers, on_head, on_failure)` answers a
  raw handler's request (`route_handler!`, `ServiceRuntime(…; handlers)`) with
  another server's answer as it arrives: event streams, large downloads,
  several cookies and WebSockets included. It says whether a request that failed was
  sent.

- `ServiceFront` closes its connection to a service when an HTTP/1 client leaves,
  also while the service is silent. Before, an event stream without events stayed
  open until the service next wrote to it.

- `write_service_manifest`, `pdf_report`, `GitRepo`'s editor and the index of
  failed addresses replace a file in one step, through `Treebars.replace_file`. A
  reader never finds the file missing: `mv(…; force=true)`, which the first two
  used, removes the old file first on Julia 1.10 and 1.11. A replaced file keeps
  its permission bits, and a symbolic link stays a link.

- Needs Treebars 0.1.18.

## 0.1.336

- Text typed into a `compose_box` while the form is being sent is no longer
  deleted. A successful send emptied the box and its stored draft whatever they
  held by then. It now takes out only the text that was sent: what the reader
  typed after it stays, in the box and in the draft, also when the answer brings
  the form or its inside again (for a box with a `draft_key`).

- A second message sent before the first was answered went out empty. It now goes
  out as typed.

## 0.1.335

- New `copy_button(text)` copies a text to the clipboard and shows whether that
  worked; `window.htmxoCopy(text)` does the same for a page's own scripts and
  returns a promise. Both also work on a page opened over plain `http` from
  another device, where `navigator.clipboard` does not exist, and in a modal
  dialog. `htmx` pages carry the runtime (`copy_script`).

- New `window.htmxoReveal(target, { open, scroll, address })` opens the tabs,
  groups and details that hide an element or a table row, and scrolls to it. An
  app no longer needs to look up the table's own buttons and click them. With
  `scripts=:after_paint`, `url_anchor_script` now also runs on a page that shows
  a table or a tabset without htmx.

- New `script_json(x)` writes a value as JSON for a `<script>` element. The
  result of a semantic page used to leave `<!--` in such an element, which can
  swallow the rest of the page.

- `fmt_bytes` writes one decimal below 10 and none above (`820 KB`, `15 MB`;
  it was `820.0 KB`, and `1000.0 KB` for 1023 KB). `texts` gives the decimal
  mark and `binary=true` the units `KiB` to `TiB`.

- `nav_sidebar` marks the link to the page being read when the page opens, with
  `active_class` and `aria-current="page"`. Every link used to be unmarked until
  the first click.

- `export_site` reports a page with a section that failed inside `safely` as
  failed, with the error's id. It used to write the page with the error article
  in the section's place and return normally. **A site build that passed with
  such a page now stops** until the section works.

- `EditorRoutes` refuses, when its form opens, a parent without a `@get index()`
  of its own. Save and Restore then showed the page of the struct around it in
  the editor's place, and Cancel and Back asked for an address without a route.

- `configure_job_queue!` passes every option it does not know to
  `DynamicObjects.configure_queue!`, so `worker_idle_timeout` and
  `worker_reply_warn_bytes` work. With several workers, `system_load_panel`
  shows each process, and the `worker_stall` watchdog restarts the stalled one;
  it used to fail at the first stall.

- A build or start of a service that ignores the request to stop is ended after
  a second. `launch_service` and `replace_service!` used to wait for it without
  a limit.

- An empty `number_cell` (`missing`, `nothing`) stands last when a table is
  sorted, upwards and downwards. **Sorted upwards it used to come first**, unlike
  in Markdown tables and columns with several orders.

- Error articles, failure toasts, loading words and the words of `choice_list`
  follow the page's language: with `__lang__ = "de"` they are German without
  `__error_texts__`. An app's own `__error_texts__`, and `texts=` or
  `error_texts=` in a call, still win. A language other than German and English
  gives English.

- New `HTMXObjects.BrowserChecks` drives a headless Chrome from a test:
  `with_browser`, `open_page`, `evaluate`, `wait_for`, `press`, `type_text`,
  `mouse_click`, `screenshot`. Chrome ends with the block, also after an error.

- New `final_answer(url)` and `final_answer(ask, target)` read a page as the
  browser ends up showing it: they follow the poller of a slow page until its
  finished answer.

- New `quarto_render(source, output; options)` renders with a time limit and
  gives Quarto's own message when it fails. It and `pdf_report` take
  `wall_seconds` (600 by default); at the limit, Quarto and the programs it
  started are stopped. `command_executor` stops such a group for every command
  built with `Cmd(cmd; detach=true)`.

- New date style `:numeric` (`2015-10-01`, German `01.10.2015`) and
  `date_cell(d)`, a table cell that shows a date and sorts by the day.

- The ids of glossary terms in a static export come from the page's address, so
  exporting an unchanged page twice writes the same file.

- `vitepress_theme_install(dir; parts=(:embed, :comparison))` also installs a
  comparison of code blocks, as tabs or side by side
  (`setupBackendComparisons`).

## 0.1.334

- A Markdown table's number column sorts cells in different units of one kind
  by size: `450 ms` before `1.2 s`, `512 B` before `3 MB`, `300 µg/L` before
  `1.2 mg/L`, and times in several units (`2m 14s`). They were compared by their
  digits alone. A unit right behind the number (`0.9s`, `1.5x`) no longer cuts
  the number short: `0.9s` counted as 0. `1.2e-5` is read as a number.

- A toast stays visible and clickable while a modal dialog is open: the toast
  region moves into the dialog in front and back to the page when it closes. The
  dialog used to cover it.

- `RecordingRoutes` waits for every page it records. With a deferring
  `operation_policy` a slow page's file held its loading placeholder. Afterwards
  the app has its own `operation_policy` again; it used to get the default one.

- `serve` also warns when a single thread answers every request with
  `parallel=false`: with one interactive thread (`julia -t 4,1`, and `julia -t 8`
  from Julia 1.12) and with one thread in all (`julia`). It did so only for
  `parallel=:interactive`.

- An app made by `create_app` listens on this computer only. The environment
  variable `<MODULENAME>_HOST` names another address (`0.0.0.0` for every device
  that reaches this one). Its start command gives requests threads of their own.
  Apps made earlier are not changed.

## 0.1.333

- A form with the class `htmxo-compose-form` is cleared only by its own request.
  A button inside it with its own `hx-post` also cleared it: every box went back
  to the text it was rendered with, and its stored draft was gone, so a later
  submit could send old text. A failed request of such a button now shows the
  page's error message with the reason, not "send failed".

- A compose form that its own answer replaces starts empty. The new box used to
  get the text just sent back from the stored draft.

- New `window.htmxoComposeClear(box)` empties one compose box and removes its
  stored draft, for a button whose success should clear a box.

- After a memoized read failed, a page that asked for it again showed the parts
  the failed run had sent with `send_ahead`, in front of the new run's own. Each
  run now starts without parts.

- HTMXObjects needs DynamicObjects 0.5.83 or later. 0.5.80 and 0.5.81 change how
  a failed property is polled and where a `remount` view reports its progress;
  its changelog says what to change in code that does either itself.

## 0.1.332

- A passage's mark in `pdf_panel` now covers words that read sideways or upside
  down on the screen: a table set sideways on an upright page, or a page stored
  turned by 90, 180 or 270 degrees. The mark was always drawn upright from where
  the words begin, so it stood beside them, sometimes beside the page, and the
  panel scrolled sideways. Marks over words that read upright stay where they
  were, also on a turned page.

## 0.1.331

- New `FileResponse(name, body; type, inline=false, headers)`: a route's answer
  that the browser saves as the file `name`. The media type comes from the
  name's extension unless `type` gives it. `name` can hold any character: the
  `Content-Disposition` header carries it percent-encoded beside a plain ASCII
  form, and a quote or a line break cannot end the header. `inline=true` shows
  the file in the browser where it can. `record!` gives the recorded file the
  extension of its name.

- New `fenced_code_lines(markdown)`: which lines of a Markdown text are fenced
  code, read from CommonMark. `pdf_report`, `numbered` documents and result
  reports use it. They used to end a block at a line such as ```` ```julia ````
  inside it and to start one at a line of inline code, so they could read shown
  code as a contents list or a metadata block, or change an id in it.

- `GitRepo(path).editor(file).versions()` asks `git log` for the one file. It
  used to read the file at every commit of the repository. The revisions and
  their fields are the same. Without a `git` program, or if `git log` fails, it
  still reads the history itself.

- A generated form shows an operation argument's default when that is an
  expression or a constant (`states::Vector{String}=["a", "c"]`,
  `limit::Int=LIMIT`). Such a choice had nothing selected and such a field held
  the constant's name, and the form sent that instead of the default. The
  control now follows the default as a computed `@param` default does: the
  request leaves it out until the reader changes it, and it is drawn again when
  an input the default reads changes. A default that names another argument
  stays blank, and the route applies it.

- `show_when=(:flag, ==, false)` and `(:flag, !=, true)` now show their field
  while the box `flag` is unticked. The script read an unticked box as no value.

- `replace_service!` rolls back and returns its receipt when the old process runs
  tasks but takes no control requests. It threw a field error and left the new
  process running.

- A test run that a signal killed is now shown as failed, with exit code 128
  plus the signal. It was shown as passed. Service builds and starts and
  `pdf_report` name the same code in their errors, where they said 0.

- **Breaking:** `overlay_bar`, `overlay_bar_style` and `overlay_bar_script` are
  gone. Nothing called them: `htmx(...; overlay=true)` loads the bar from
  `/overlay/bar.js`, as before.

## 0.1.330

- A screen reader now reads the words on a PDF's page in `pdf_panel`. They
  follow the page's name ("page 2 of 5") in the order the file gives them, and
  in its language where the file names one. PDF.js's text layer lays them unseen
  over the page's picture. The pages near the panel's view have their words, and
  always the one after them, so a screen reader reads on from page to page. A
  scanned page has no words and keeps its name.

- The words on a PDF's page can be selected with the mouse and copied, and the
  browser's search finds them on the pages near the view. Marks take the pointer
  and clicks as before. A drag across a mark selects the words under it and does
  not follow it.

## 0.1.329

- A screen reader now finds the pages of a PDF in `pdf_panel`. Each page is an
  image named by its place in the file, "page 2 of 5", in the panel's own words
  (the `page` text of `pdf_panel_texts`, so "Seite 2 von 5" in German). Before,
  a page was a bare canvas that no screen reader announced. The words on a page
  are still not read out: the panel's "Open file" link leads to them.

## 0.1.328

- The pages of a `pdf_panel` always fit the panel. They were laid out again only
  when the window was resized. A panel that something else narrowed (a table
  sizing its columns, a sidebar, the page's own scrollbar) scrolled sideways,
  and one in a table row hidden during a resize came back with pages 200 px
  wide. The pages now follow every change of the panel's width, and a hidden
  panel waits until it is shown again.

- An open PDF no longer keeps a table wider than a narrower window. In a column
  sized by its content, a panel now takes its width from its title line and
  controls (at least 200 px), not from the pages drawn in it.

- A `pdf_beside` or `pdf_overlay` panel hidden during a window resize keeps the
  size the reader gave it, and a new width while the file is still loading no
  longer ends in "The file could not be shown".

## 0.1.327

- `render_markdown` keeps the number an ordered list starts at. `33. a` followed
  by `34. b` renders as `<ol start="33">` and reads `33. a`, `34. b` in Markdown
  (`?plain`) and plain text. Every such list used to start at 1 again, so a
  reference to "item 34" named the wrong item. A list that starts at 1 renders
  as before. HTML that a caller matched exactly now has the `start` attribute on
  the other lists.

## 0.1.326

- Several slow requests at once no longer block the app when they get no poller:
  requests from curl, Markdown reads (`?plain`), form posts without htmx, swaps
  into nothing (`hx-swap="none"`), a route with a declared response type, and
  every route under `OperationPolicy(:blocking)`. Such a request still gets its
  whole answer. The answer is now computed on a free `:default` thread, as
  0.1.325 does for pages with a poller. It was computed on the thread of the
  request, so with `julia -t 4,4` three such requests stopped every other one.

- When no `:default` thread is free, such a request computes its answer on its
  own thread, as before, after at most 0.02 s. `@direct`, `@sse` and `@ws` routes
  always do. A route's body now finds `:default` in `Threads.threadpool()` in
  these requests too. It still sees what a middleware put into
  `task_local_storage()`.

- `ServiceQuickStart` works on Julia 1.13 and 1.14. On 1.13 it failed with a
  `BoundsError`, and on 1.14 it refused every change, because these versions
  store what a package was built with in another form.

## 0.1.325

- Several slow pages at once no longer block the app. The body of an ordinary
  route (one without `@queued`) now computes on a free `:default` thread, also
  after the route's first run. It used to compute on one of the threads that
  answer requests, so with `julia -t 4,4` one slow page got its poller after
  0.3 s, but of two at the same moment one could wait until the other had
  computed, and three stopped every other request.

- While application compute holds every `:default` thread, a body still starts on
  a request thread, so pages keep answering. With two or more request threads
  such bodies leave one of them free, and new requests start only there. With one
  interactive thread (`julia -t 8,1`, or `julia -t 8` from Julia 1.12) or none, a
  body waits for other bodies before it takes the requests' thread.

- `@queued` keeps its meaning: such a route always computes on `:default`,
  through the job queue. A body that reads `Threads.threadpool()` now finds
  `:default` where it found `:interactive`, and shares those threads with the
  app's own work.

## 0.1.324

- A `@queued` route's computation that nobody watches is dropped after
  `abandon_after` in two cases where it stayed in the queue for good. One is a
  computation that reached the queue late: the task that drops them had stopped
  by then. The other is a dropped one that its page asked for again: it was
  queued again as work that is never dropped. It is now that page's job again,
  which its polls keep and which is dropped without them.
- A `@queued` route's computation is not dropped while a request waits for it:
  one still waiting for its first answer, or one that waits for the result (a
  Markdown read of the route or of its poll URL, or a blocking `dispatch`),
  however long that takes. The latter answered an error once the wait in the
  queue passed `abandon_after`, or never.
- A Markdown read of an operation's poll URL answers the failure when the
  operation fails. It kept waiting: for `stall_after` (600 s by default), and
  without end on a `@queued` route.
- On Windows, `replace_service!` sees that a process it did not launch has
  exited. Windows takes about two seconds to refuse a connection to it, and the
  check gave up before that. The replacement succeeded, but its receipt said the
  old process had not stopped, after waiting the whole `stop_timeout`.

## 0.1.323

- On Julia 1.14, time that Julia spends compiling no longer counts as time a
  route spends working. Julia adds a compile to its clock only when that compile
  ends, and 1.14 runs compiles side by side, so one that was still running
  looked like a hang. The first `dispatch` of a route in the same process could
  then answer with its poller instead of its result, `prewarm_workload!` could
  report a timeout during one long compile, and a route's first body could start
  on a request thread. Earlier Julia versions are unchanged.

## 0.1.322

- A process `replace_service!` launches without a build, by a
  `ServiceQuickStart` or with `build=false`, takes over the list of methods the
  old process had to compile, and answers it to the next build. Until now that
  list was lost with the old process, so the full build after a quick start
  compiled only what the image already held and the few methods of the minutes
  in between. The receipt's `methods.list` is `:kept` then. A process that runs
  an older version cannot take the list, and `methods.list` is `:unavailable`.

- A quick start no longer takes a function that calls `reflect(Root)` or
  `select_routes(Root; …)`, for example to choose the manifest's routes, as one
  that can run every route.

## 0.1.321

- `ServiceQuickStart(launch, :Package)` prepares a process that serves an edited
  package without building it. The process loads the image the package already
  has, then the functions that changed since, and waits. Passed as `launch` to
  `replace_service!`, it skips the build and takes over like any other
  candidate. `built="old/Package"` names the directory the image was built in
  when each release has its own.

- An edit that needs a full build is refused before anything is replaced, and
  `refused` names each definition: a changed or removed route, property,
  constant, type or macro, a removed method, another version of a dependency,
  and a function that ran while the package was built or that `__init__` can
  reach.

- The receipt of `replace_service!` has `quick`, with the package and the loaded
  `changes`, when the new process runs changed functions on an earlier build. It
  is `nothing` for a complete build, which should follow.

- `precompile_service` records in the package's image which of its functions ran
  while it was built. A package built with an older version has no such record
  and is refused a quick start until it is built again.

## 0.1.320

- `replace_service!(targets, name; launch=RunningService(origin))` switches to a
  process something else started. It skips the build and the start, and reads
  the generation and manifest from the process. Start it with
  `HTMXO_SERVICE_TASKS=wait` so its tasks wait for the handover. A rollback
  leaves it running, or asks it to exit with `stop_on_rollback=true`. A service
  that was restarted at its old origin is accepted too, with its tasks running.

- A replacement may serve other routes than the process it replaces. Until now
  `replace_service!` refused it, and the front had to be rebuilt. A
  `ServiceFront` now composes a plan from the candidate's manifest and the other
  services', and routes by it from the moment it switches. When they conflict,
  or a changed route no longer fits the plan of a `ServiceRuntime` target,
  nothing switches and the receipt's `error` says why. The receipt's `routes` has the
  routes `added` and `removed`, and a rollback restores the old ones.

- `switch_front_target!(...; adopt_routes=true)` does the same for one front.
  `mount_front_admin!` takes `adopt_routes=true` on `switch`, and answers
  `POST path/check` with whether a switch would be accepted. A front or runtime
  in another process needs this version to take over changed routes; with an
  older one the replacement is refused before it switches.

- A route counts as run before anyone can read its first result. Before, a
  request that arrived just after that result could be placed as the route's
  first run once more. A memoized route whose first run failed is a first run
  again the next time, as a `@fresh` one already was.

## 0.1.319

- A replaced service answers its first requests without compiling them.
  `replace_service!` with `build=true` asks the old process which methods it had
  to compile while it ran, stores them in `service_methods/<service>.jl` in the
  service's package, and builds the package with them. Any package whose
  workload calls `precompile_service(Root, manifest)` takes part, without a
  change to the caller. The list grows with each replacement, and drops what the
  new version of the package no longer has. Closures that an edit renumbered are
  found again by their file, order and code. Only the types named in
  `precompile(<type>)` lines are read from the file, so a damaged list runs
  nothing.

  The first build after new methods were recorded takes longer: it compiles
  them. The file belongs to one checkout, so commit it only to ship the list
  with the source; otherwise ignore `service_methods/`.

- `precompile_service(Root, manifest; routes=false)` compiles the stored list
  without compiling every route of the service.

- `ServiceLaunch(...; record=true)` starts the process with Julia's
  `--trace-compile`, writing to a file in the launch's `dir`. `record=false`
  turns it off. A `LaunchedService` has the file as `trace`, and `methods`, the
  counts of what its image holds from the list. The receipt of
  `replace_service!` has the same counts as `methods`, with `list` saying
  whether this build updated it.

- A page that opens or swaps in many sortable tables is laid out a few times
  while their sticky toolbars and headers are measured, not several times per
  table. The table runtime now reads the sizes of all new tables before it
  writes any, a nesting level at a time, and writes only what changed. What it
  writes is the same. A page of 45 tables with 23 nested ones went from 140
  layouts to 8 in Chrome (snag `sticky-table-mea-55ea1abc`).

- On HTTP.jl 2, HTMXObjects needs version 2.11 or newer. The package no longer
  built on 2.4 to 2.10, which `[compat]` still admitted, so an app that had
  recorded one of them failed to precompile. Resolving such an app now moves its
  HTTP.jl. The supported HTTP.jl 1 versions are unchanged.

## 0.1.318

- The first request `serve` receives for a route gets its poller before the
  route's body compiles. Julia compiles under one lock, so a slow first
  compile used to hold back the poller of its own request and every request
  thread that needed anything compiled. Now a route's first requests are
  answered on a free `:default` thread other than thread 1, and its first
  operation starts there once the poller is compiled. When application compute
  holds every such thread, both start on the request's pool after 0.1 s. Later
  requests are unchanged. A route first requested while another body is already
  compiling still waits until the compiler finishes the function at hand, and a
  `@queued` route's first call is not held for its poller (snag
  `cold-route-body-09f5f874`).

- An in-process `dispatch` that is a route's first call does not count the time
  spent compiling against the grace period, so it still answers the result of a
  quick route rather than a poller.

- The way to a poller is compiled once for all routes, Treebars' part of it
  included. Before, every route's first poller compiled it again, and what
  watches a running operation compiled on a request thread.

- A route parameter named like one of Treebars' poller options (`label`,
  `chrome`, `pause`, `texts`, `parent`, …) now reaches the route when its
  operation is polled. It used to set the poller's option instead, and
  `chrome="wide"` answered an error.

- `serve` warns when it starts with several threads but no interactive one
  (`julia -t 4` before Julia 1.12): requests then share thread 1 with
  application code. `julia -t 4,4` gives them threads of their own.

- The `timeout` of `prewarm_routes!` and `prewarm_workload!` no longer counts a
  compile that is still running. Julia adds a compile to its clock when it ends,
  so with several threads one that lasted longer than `timeout` was reported as
  "no answer".

- In a hierarchical `master_detail_table`, the ⓘ of a branch stays inside its
  cell when the branch's label wraps. Before, the label took the cell's whole
  width and pushed the ⓘ over the next column. The ▸ before a branch's label
  (`detail_toggle=:label`) had the same problem.

## 0.1.317

- `service_settings(; prefix, contract)` reads what one process of a split app
  needs from environment variables: its slice, the token, its peers' addresses,
  the contract version and where to write its manifest. Without a token it
  returns `nothing`, and the app runs unsplit. `ServiceRuntime(plan, settings,
  app; ...)` builds the runtime from the result and writes the manifest. An
  incomplete setting is an `ArgumentError`.

- `dispatch(...; peer_timeout=1)` sets how long one call waits for another
  service, in place of the runtime's `request_timeout`. After it the call
  answers 502. A route the process answers itself is not limited.

## 0.1.316

- A table's Markdown marks how its columns are aligned (`--:` right, `:-:`
  centered, `:--` left), and a `pdf_report` PDF aligns them as the page does:
  number columns and `ColumnSpec(align=:right)` at the right, text at the left.
  Before, the PDF centered every cell of a captioned table and put the numbers
  of any other table at the left. This changes the separator line of such tables
  in `?plain` answers and `to_markdown_string`; a table without alignment is
  written as before, except that `render_markdown` states one for every column
  (`:--` where the source has none). Needs HTMX 1.4.13.

- A docstring on one line of a `@param begin … end` or `@header begin … end`
  block documents that input. Before, the line was dropped and the input did not
  exist. A line that declares no input (`@param a, b::Int`, `@param x[1] = 2`)
  was dropped too, and is now an `ArgumentError` when the struct is defined.

- With `record_dir`, an `?error` read of a route in an `@include`d object
  records the whole page, as one of a root route does. It used to save only the
  error nodes, under the page's own path.

## 0.1.315

- `htmx(body; kb_ask=true)` loads the Knowledge Base Ask script once in the
  page head. Ask and the overlay bar are independent and both default to off.
  `@htmx` and `serve` now recognize the exact `src` addresses `/overlay/ask.js`
  and `/overlay/bar.js` as belonging to the KB. Other attributes still get
  the usual mount checks (snag `kb-ask-runtime-a-760728ee`).

## 0.1.314

- `SemanticDisclosure("Model", tabs; mount=:on_open)` lets a reader open a
  large section in an offline HTML report without building its elements at
  page load. The first open needs JavaScript. Reopening keeps the same body
  and selected tab. Existing disclosures stay eager (snag
  `open-a-static-re-4063fbf9`).

## 0.1.313

- `semantic_app(...; presentation=:tabs, selections=...)` links a parameter
  to AlgebraOfVega marks and bound table rows on a static page. A finite
  `@options` list can depend on one other choice. Changing it keeps an
  available key or selects the first enabled option. See the browser guide.
  (Snag `use-an-htmxobjec-e6346461`.)

- `precompile_routes!` now asks `DynamicObjects.precompile_indexed_property!`
  to compile each route's property call. Renaming a private DynamicObjects
  method used to silently drop the corresponding request. **Breaking change**
  for projects using DynamicObjects before 0.5.75 or Treebars before 0.1.8.
  Update both dependencies so a route that always throws can precompile
  alongside the other routes.

- The message of a fault about a `Bool` input stands under the whole control:
  the box with its label beside it, then the message, then the help text.
  Before, the page put it between the box and its label, or, for a box in an
  input section or a `Records` card, at the end of the section or the list. The
  message of a fault about a group of checkboxes now stands after the choices,
  as under radio pills, not above the first one (snag
  `a-fault-about-a-ea7d89c8`).

- Setting an input back to the value of the result a fault kept on screen
  clears the fault: the message under the field, the field's `aria-invalid`
  and `aria-describedby`, and the result's fade. The page asks nothing, since
  the result already answers those values. Before, no request went out (the
  result's key matched) and the message stayed until another value was
  answered, so switching a `Bool` back left its fault for good (snag
  `fault-message-st-3662cf85`).

- The help text of a generated `Bool` control, switch or checkbox, stands below
  the control's label. Before, Pico's rule for the text under a field pulled it
  up by 12 px (`--pico-spacing` × 0.75), over the last line of the label. A
  fault message at such a control no longer covers its box either (snag
  `generated-bool-h-227b1448`).

- A generated `Bool` control, switch or checkbox, has the same room below it as
  a generated slider or row of pills (`--pico-spacing`, 16 px). Before, it had
  only the 6 px Pico puts under any label, so in a sidebar the switch read as
  the heading of the control below it. A hand-placed `cinput` keeps Pico's
  spacing (snag `switch-row-gap-s-74f80899`).

- A `ServiceLaunch` with `build=true` now builds when its process inherits a
  `JULIA_LOAD_PATH` without `@stdlib`, as under `Pkg.test`, and the project
  does not depend on `Pkg`. Before, `replace_service!` rolled back at `build`
  with "Package Pkg not found in current path". The build appends `@stdlib`
  after the inherited entries, so the project still resolves as it does when
  the service runs. It also uses strict precompilation so a compile error in
  the project or a dependency stops the build. On Julia 1.13 a broken package
  could print an error and still let the launcher start the candidate.

- A `ServiceFront` answers a service connection that resets (RST) as a
  `backend_gone` refusal: 503 `known-clean` for a safe method, 502 `unknown`
  otherwise. Before, the reset escaped as an unhandled 500 without the front's
  headers, because HTTP.jl raises it as a `SystemError`. Windows resets the
  connections of a process that is killed, and every platform does when a
  service closes a connection with request bytes unread. The WebSocket
  handshake and relay handle the reset the same way. A service runtime's call
  to a peer that resets answers its usual 502 ("the operation outcome may be
  unknown"), and `service_observations` reports that peer `:unavailable`.
  The `ServiceFront` docstring now says that HTTP.jl itself sends a safe
  request once more, to the same target, when its kept-alive connection fails
  before the answer.

- An `@include` mount that shares a property name with sibling HTTP route
  declarations on the same bundle (such as `@get index`, `@post index`, and
  `@include index(id)`) now records `:reads` edges and `property_nodes` only
  for its own mount construction property in `application_descriptor` and
  `service_plan`, rather than for every same-named declaration on the parent
  type. A read-only `ServiceSlice` serving routes under that mount no longer
  falsely requires sibling mutation routes guarded by another service's
  resource.

- `openapi` reflection of `JSONResponse{T}` payload structs no longer mutates
  undocumented modules or breaks downstream incremental precompilation:
  `_type_docstr` now queries `Base.Docs.meta(mod; autoinit=false)` and returns
  `nothing` when the module defines no docstrings, instead of calling
  `Base.Docs.meta(mod)` (`autoinit=true`), which evaluated a `__META__`
  binding into closed foreign modules.

- A `semantic_app(…; url_state=true)` form that joins the page through an
  htmx swap (such as a queued initial page load whose progress shell swaps the
  rendered page in, or a `lazy` fragment) now applies the page's URL query
  parameters to its controls once on `htmx:load` (tracked per form so partial
  control refreshes never re-apply stale URL values over reader edits). Hidden
  `@relevant` choice controls whose server-side render ignored the URL parameter
  now also receive the URL value on load, and updating controls that remain
  hidden no longer triggers spurious dependent-control refreshes or duplicate
  initial result requests.

- A crowded table no longer breaks ordinary words every few letters to fit its
  pane. Below its preferred width (16rem, or 40% of the room) a long text
  column now narrows only while it keeps half of that width and every ordinary
  word and number that fits it whole. If the table does not fit so, the column
  stays at its preferred width and the table scrolls in its own box, as before
  0.1.221. Before, a five-column table of German districts in a 498 px pane
  cut its names into pieces of three to six letters. Identifiers, paths and
  URLs still break where that lets the table fit.

- Numbers in a crowded table no longer break over two lines ("10.88|4") in a
  pane whose width is not a whole number of pixels. The columns were sized for
  the width rounded up and came out a fraction of a pixel too narrow.

- A route is compiled once for all the query parameters its requests send.
  Before, each new set of parameters a route received (`?q=x`, `?q=x&limit=5`,
  …) compiled the route's dispatch, runtime-job and memo chain again on its
  first request: 15 statements and about a second on a loaded host. In one
  KnowledgeBase compile trace, 27 of the 100 route names seen arrived with more
  than one set (`rowsearch` with 25). A request now
  fills in each keyword it omits whose default is a literal (`""`, `50`,
  `:all`, `true`, `nothing`, …) or names a global constant, so the route sees
  every one of those keywords. A request that omits such a keyword and one
  that sends its default share one cache entry. A default that reads a
  property, another argument, a non-constant global or a fresh value
  (`String[]`) is still evaluated by the route itself, and a route's
  validation sees the parameters as sent.

- A table wider than its column (a window-tall box that scrolls both ways)
  keeps its header just below the table's sticky line (its toolbar, an app's
  sticky header at `--htmxo-sticky-top`, or the window's top) when the page
  itself scrolls past the box's top, as `scrollIntoView` on a row or a long
  scroll gesture does. Before, the header stayed at the box's top and went
  under the toolbar, which covered a `header_groups` row. The table runtime
  gives the header the box's top as `--htmxo-box-top` on each scroll.

- On a page zoomed by a pinch (a phone's desktop view), the rows scrolled
  beneath a stuck table header no longer show through it: before, they showed
  as dotted lines where two header cells meet and as a pixel row along the
  header's top. Each stuck header cell lays the line's background
  (`--htmxo-sticky-bg`) beneath itself, so the header's text and rules are
  where they were; a `header_groups` header's text is now drawn in subpixel
  colours, as a plain header's already was.

- A table whose stuck header ends at the window's edge no longer scrolls the
  page one pixel sideways. The background a stuck header cell lays beneath
  itself reached a pixel past the table's outer edge, and a table that fits
  its column has no scroll box to hold that pixel, so the page did (the KB's
  published branches table at 980 and 1400 px). It now covers the same pixels
  as a shadow, which takes no room: a table that fits leaves the page's width
  alone, and a wide table's box scrolls no further than its table.

- Error logs no longer print a request body's content as `body_params:`. A
  body that is not a form, such as a file uploaded with curl's
  `--data-binary @file` (labelled `application/x-www-form-urlencoded` by
  default), reads `(raw body, <n> bytes, <Content-Type>)`; a body that does not
  parse reads `(unreadable <format> body, <n> bytes)`, because a JSON parse
  error quotes the bytes at its fault. Field names are escaped onto one line.
  `__undeclared_params__` likewise reads no names from such an upload, and its
  one warning says they were not checked, instead of reporting the upload's
  text as unknown parameters.

- A crowded table narrows a long text column below its preferred width
  (16rem, or 40% of the room) only when that lets the table fit. A table too
  wide either way keeps such a column at that width and scrolls in its own
  box, its words whole, as before 0.1.221; since 0.1.221 the column fell to a
  few letters per line while the table still scrolled.

- Vendor and linked-runtime assets reuse their gzip representation after the
  first eligible request. Encoding negotiation, middleware transformations,
  versioned URLs and static exports retain their existing behavior.

- Browser lifecycle handlers track live fragments and controls incrementally,
  avoiding repeated page-wide discovery after small updates. Stream dispatch
  still reaches current replacements, and table swaps retain held widths and
  sticky geometry.

- Table-filter events count hidden items correctly for every predicate name,
  including `constructor`, `toString`, `hasOwnProperty` and `__proto__`.

- Runtime job tracking indexes active computations directly by their job,
  removing an intermediate ID lookup while preserving job and poll lifecycles.

## 0.1.312

- `locale_texts` selects an app's translated labels and checks that template
  overrides keep the same placeholder names. Translations can reorder or
  repeat names. `fill_text` substitutes supplied values once, leaving unknown
  names and braces in inserted text intact.

## 0.1.311

- `SemanticProse(doc; heading_scope="first")` gives a `# Usage` heading
  the HTML ID `first_usage` and sends `[Jump](#usage)` to `#first_usage`.
  Give each block a distinct scope when several documents share a page.
  This works in the initial response and static exports. Other links, authored
  anchors, non-HTML output and calls without a scope keep their old behavior.

## 0.1.310

- `number_cell(x, content; attrs...)` shows custom text or nodes while sorting
  and exporting by the same value as `number_cell(x)`. For example,
  `number_cell(0.123, (h.strong("12,3"), " %"))` shows **12,3** % and writes
  `0.123` to the CSV download.

## 0.1.309

- In an open `Records` card, where the editable name sits depends on the
  card's width alone, never on the name's text. The name starts 12rem wide: in
  a card with less than 12rem left beside Include, every sidebar card among
  them, it always has the row under Include to itself; in a wider card it
  always sits beside Include and fills the rest of that row. A name longer than
  its box still wraps inside it. Before (0.1.196), a short name sat beside
  Include and a longer one took the row under it, so editing a field that an
  automatic name follows (`label_from`) moved that field and every card below
  it by a row whenever the name crossed that width: in a sidebar, `50% q 12 ×
  27` gave a head 38 px shorter than `100% q 24 × 11`. A folded card is as
  before: a short name stays beside Include. Snag `record-label-rew-dc082989`
  (reporter Bruno), decision `0aez6r6`.

## 0.1.308

- The tabs of a titled tabset (`tabset(…; title)`) that do not fit beside its
  title stand at the start of the next line, 0.4rem (6.4 px) under the title,
  as a heading row with `justify-content: space-between` and a 0.4rem row gap
  wraps (`tabset_styles`). Before, they stayed at the right edge, 0.2rem
  (3.2 px) under the title. Tabs that fit beside the title stay at the end of
  its line, and the sidebar and panels stand where they stood, whether the
  tabs wrap or not. Snag `titled-tabset-ke-ece9191a` (reporter Portfolio).

## 0.1.307

- `prewarm_routes!(…; operations=true)`, and so `prewarm_workload!`, warm the
  operation stream (`serve(; operation_stream=true)`, the default) even when
  every answer is ready at once, as in a recorder that has already asked for
  each page. The `:htmx` probe's finished run opens the stream for the poller
  it gets and reads it to the final answer before its poll, which the stream's
  pushed answer then answers; its `requests` count includes the stream. A
  browser navigation asks a fragment that answered at once once more with the
  prewarm token, so that it defers, and follows it through the stream: one more
  `:browser` and `:stream` row, and one more run of that route, per address
  and navigation. Before, the stream was opened only for a fragment still
  running when the navigation asked for it, so a fast warm-up left the
  stream's response head, sends and timers to the first slow answer of a
  process built from it. On one thread, as in every precompile worker, the
  token defers every eligible answer; with several, a route that finishes
  before its poller is drawn still answers at once. Snag
  `prewarm-operatio-b4a4d21d` (reporter Bruno).

## 0.1.306

- A caption sits on the chart or table it heads (`caption_style`): no padding
  above or below it, and 0.15rem (2.4 px) to its content, so a figure's heading
  no longer reads as belonging to the figure above. Before, Pico's unlayered
  `figure figcaption { padding: .5rem 0 }` added 8 px above and below every
  caption, and the caption kept 0.5rem to its content: 16 px from a heading to
  its own chart, 9 px to the chart above. A captioned figure now also has the
  1rem below it that its rule always stated; Pico's `figure { margin: 0 }`
  overrode it, because that rule sat in `@layer htmxo`. Both rules are now
  unlayered, as the caption's buttons are. A page's own figure rule placed
  after them still wins, and a compact table's caption keeps its 0.25rem.
- A titled tabset (`tabset(…; title)`) starts its sidebar and panels 0.4rem
  under its title row, not 1rem (`tabset_styles`). Tabsets without a title,
  and a sidebar folded into a panel (`data-htmxo-sidebar-panel`), are
  unchanged. Snag `i-measured-the-v-4a847598` (reporter Portfolio), design
  decision `0ee60qb`.

## 0.1.305

- PDF.js, which draws the PDFs of a `pdf_panel`, is vendored like the other
  libraries. On a page whose `assets` name a vendor mount (`:vendor` or a
  prefix), a panel loads PDF.js 4.10.38 from that mount instead of jsDelivr, so
  a static folder shows its PDFs without the internet. The shell names the copy
  in an inert `<template id="htmxo-pdfjs">`, and panels in fragments find it
  too. A page that takes its libraries from the CDN is unchanged, and
  `pdf_panel(...; pdfjs)` still names another build. A panel still carries
  `data-htmxo-pdfjs`, empty without `pdfjs`, so an app that rewrites it to
  its own build keeps that build.

- `vendorfiles()` serves PDF.js below `/vendor/pdfjs/`, and
  `copy_vendorfiles` and `vendor_head` know it as `:pdfjs`.
  `copy_vendorfiles(dir; pages)`, `export_site` and `offline_site` carry its
  3.7 MB only when a page or fragment holds a `pdf_panel`;
  `copy_vendorfiles` without `pages` writes it with the rest. The first
  `vendorfiles()` or `copy_vendorfiles` on a machine downloads 10.3 MB more
  than before.

- **Breaking:** a bundle with a `pdf_panel` whose vendor folder was copied
  with a `packages` list, or by an earlier version, lacks PDF.js, and the
  panel no longer falls back to jsDelivr. Add `:pdfjs` to the list, or copy
  the folder again.

## 0.1.304

- The Reset of a `semantic_app(…; presentation=:tabs)` page and the Add of a
  list of records are small secondary buttons: 15 px text, about 32 px tall,
  with the light border of a pill that is not chosen. Before, they were
  50 px tall with a dark border, because Pico's button rules overrode the small
  size the package gave them. A caption's button (`class="caption-action"`,
  such as AlgebraOfVega's `caption_share_button`) placed outside a caption has
  the same look, so `h.div(parts.reset, " ", caption_share_button(""))` in a
  `layout` function is a row of small actions. On a touch screen they are 44 px
  tall. A caption's own buttons are unchanged (snag `semantic-reset-s-334baac0`).

## 0.1.303

- On a touch screen (`pointer: coarse`: a phone, a tablet, a phone's desktop
  view) the pills of a choice are at least 44 px tall, as the other small
  controls are since 0.1.239, with round ends and the same text: a
  `radio_group`, a generated single choice up to `radio_max` options, a vector's
  checkbox pills, the smaller ones in a `Records` card, and the pills in a
  `card_deck`'s bar (`htmxo_utility_styles`). They were as with a mouse, 34 px,
  26 px in a record's card and 28 px in a deck's bar (44 px on a phone since
  0.1.238). A mouse keeps them as they were. Snag
  `choice-pills-34p-187ea69a` (reporter Portfolio).

## 0.1.302

- A `tabset` can stand in its title's row and look like small buttons.
  `tabset(…; title=h.h4("Decay"))` puts the heading at the left end of a row
  and the tabs at its right, or below the heading where the two do not fit.
  `bar=:buttons` draws the tabs as small buttons, the open one filled in the
  text color, at least 44 px on a touch screen. `sidebar=controls` puts content
  beside the panels, below that row, as `app_layout` does. Each works alone.
  The tabs' place in the URL, their keyboard use, lazy tabs and static export
  are unchanged, and so is a tabset that passes none of the three. A custom
  `layout` of `semantic_app(…; presentation=:tabs)` can draw a card this way:
  title and tabs, controls, result.

## 0.1.301

- A `pdf_report` PDF writes every hyphen as the page does. Before, Typst read a
  `-` before a digit as the minus sign `−` in some places and not in others, so
  one table cell printed `−0.012 (-0.024 to 0.000)`, and a bold `COVID` followed
  by `-19` printed `COVID−19`. `-?` printed as nothing, and `-10–-5` lost the sign
  of its second number. A negative number in an English PDF now has the `-` it
  has on the page throughout; German tables write `−` as before, and
  `table_texts(; minus="−")` writes it in an English table, on the page and in
  the PDF. A script that reads such text from a PDF needs the new characters.
  The alt text of an image written as `![…](…)` within a line of text also keeps
  its typographic quotes, which the PDF left out.

## 0.1.300

- Where no uncertainty or interval sets the digits, a rounded number keeps the
  zeros of its three significant digits: an R-hat of 1.0004 is `1.00`, where
  0.1.297 wrote `1`, which reads as exact. A number that three digits state
  exactly stays short, `2` and `12.5`. This is `format_number` and
  `number_cell` with an `uncertainty` that is missing, `NaN`, zero or infinite,
  `format_interval`, `interval_cell` and `IntervalEstimate` cells without
  bounds, with a width of zero or with an open end (`120 (81.0–∞)`, before
  `120 (81–∞)`), and their browser twins `htmxoFormatNumber` and
  `htmxoFormatInterval`. `sigdigits` and `max_sigdigits` write what they wrote.
  An app that compares such text in its tests needs the new text.

## 0.1.299

- `serve(; compress=true)`, the default, now compresses answers with zstd for a
  client that lists `zstd` in `Accept-Encoding` and does not prefer gzip by
  q-value. Browsers list it over HTTPS and on localhost. Every other client gets
  gzip level 6 as before. Compressing a 793 KB page of inline chart data takes
  3.4 ms instead of 27.6 ms and gives 281.0 KB instead of 282.4 KB. This covers
  buffered answers, event streams (`@sse` routes, the page's operation stream,
  answers streamed from `send_ahead(...; keep=true)`) and the event streams a
  `ServiceFront` compresses. The package's own script and style files stay
  gzip, compressed once and reused. `compress=false` still turns all of it off.
  A client that announces `zstd` must be able to decode it, so a script that
  copies a browser's `Accept-Encoding` now receives zstd.

- New dependency: CodecZstd. An app that pins its dependencies in a
  `Manifest.toml` resolves it when it moves to this version.

## 0.1.298

- Declare remote event channels with `subscribes` on a `ServiceSlice` or
  `service_manifest`. The owner sends markers to each declared listener
  through the authenticated peer transport. Pass `on_gap` to
  `subscribe_events` to refresh state on registration and after possible loss,
  including a peer replacement while no markers are being published.
  The service topology shows the listeners and the monitor counts gaps.

## 0.1.297

- `format_number(x; uncertainty=se)` and `number_cell(x; uncertainty=se)`
  write an estimate with the digits its uncertainty supports, for a table that
  shows the two in separate columns: 65.89553420425894 with a standard
  deviation of 1.205 is `65.9`, and -58,773 with a standard error of 1,235 is
  `-58,800`. `x` is rounded at the second significant digit of the
  uncertainty, as `format_interval` rounds at its interval's width. A missing,
  `NaN`, zero or infinite uncertainty leaves three significant digits and
  every whole unit. `htmxoFormatNumber(x, {uncertainty: se})` does the same in
  the browser. Sorting and the ⬇ CSV keep the exact number.
- `format_interval`, `interval_cell`, `IntervalEstimate` cells and
  `htmxoFormatInterval` no longer write every digit where the interval sets
  none: without bounds, with a width of zero (or of rounding error), or with
  an open end. Each number then keeps three significant digits and every whole
  unit: `65.9`, not `65.89553420425894`, and `120 (81–∞)`, not
  `120.123456789 (80.987654321–∞)`. An app that compares such text in its
  tests needs the new text. `digits`, `sigdigits` and `max_sigdigits` still
  decide where they are given: `max_sigdigits=15` writes the long form.

## 0.1.296

- A page with several browser-computed (`@browser`) results that pass the same
  data to their modules holds that data once. A fixed argument of 1 KB or more
  as JSON is an element of its own, named from its content, and each binding
  names it; smaller ones stay in the binding. An article of ten pictures that
  share hourly weather series goes from 9.9 MB to 3.9 MB of HTML (1.43 to
  0.68 MB with gzip). Applications change nothing, and a module still gets its
  own copy of the data at each call.

- A `@browser` result keeps its module, data and binding when another result
  that shares them is left out of the page. In 0.1.295 the first `semantic_app`
  built for a request carried them alone, so a public export that dropped it
  (`private(semantic_app(a))`, or a `public=` stand-in showing the same app)
  left the others without. The page now writes the copy with the first result
  it shows, and keeps it when an htmx swap removes that result.

## 0.1.295

- Pages with browser-computed (`@browser`) `semantic_app` results emit smaller
  static and live HTML with less duplication across mounts, variants and tabs:
  - `semantic_browser_script()` is now a registered `htmx()` shell runtime
    block (`htmxo/semantic_browser.js` under `runtime=:linked`, loaded lazily
    for `[data-htmxo-browser]` under `scripts=:after_paint`) instead of being
    inlined inside each mounted `semantic_app`. **Breaking for hand-built
    `<head>`s without `htmx()`**: pages that build their own `<head>` and mount
    `@browser` results now include `semantic_browser_script()` once per page,
    alongside `semantic_follow_script()`.
  - Identical `browser_module` sources shared across several `semantic_app`
    mounts on the same HTTP request are embedded once per page instead of once
    per mount.
  - Finite inputs read only inside `bound(...)` (and `@relevant` dependencies
    behind them) are probed like `@browser` reads instead of blindly
    multiplying variant templates.
  - Multi-variant browser views that share a common wrapper and child sequence
    automatically decompose into per-child `data-htmxo-slot` slots: invariant
    children emit once directly in `.htmxo-browser-view` (zero templates,
    never swapped), varying children get independent templates keyed only by
    the minimal subset of finite inputs that changes them, caption numbers in
    `numbered(...)` documents stay aligned per slot, and structurally differing
    variants fall back to whole-view swaps.
  - `render_table(bound(...))` omits `<tbody>` rows inside inert variant
    `<template>`s and inside initially inactive tab panels
    (`data-htmxo-browser-hydrate`), hydrating them in the browser on swap or
    tab reveal (including `?tab=...` loads) and re-measuring column widths,
    while keeping server-rendered rows in the initially open tab and full
    Markdown/PDF output.

## 0.1.294

- Event channels between services. A channel is a declared resource with one
  owning slice (`resources=[:panels => [:events]]`, `owns=[:panels]`).
  `publish_event!(channel, marker)` announces a short string marker; it uses
  the calling request's runtime, else `default_service_runtime()`, so loops
  and data-layer writes publish without a runtime passed to them, and
  `publish_event!(runtime, channel, marker)` names one. The owner, or an
  unsplit process, delivers at once: each `subscribe_events(f, channel)`
  callback runs, in registration order, before every open
  `event_feed(channel)` gets the marker. A feed coalesces identical waiting
  markers; `take_events!(feed; timeout=Inf)` takes everything waiting, and
  returns `String[]` on timeout and `nothing` once closed. Any other service
  queues the marker without blocking (`:queued`, or `:coalesced` when the same
  one is waiting) and posts batches to the owner's current peer target over
  the authenticated `POST /__htmxobjects/services/events`, so delivery
  follows `switch_service_peer!`. Delivery is at most once: a failed or
  refused batch is dropped and counted, never retried. Subscribing, or
  opening a feed, outside the owner is an `ArgumentError`.
- `service_observations` snapshots gain `events`, one record per channel with
  published, delivered, received, forwarded, coalesced, dropped, pending and
  subscriber-error counts, the process's subscribers and feeds, queueing-to-
  answer latency and the last error. The Services page shows them as an Events
  table. Older peers omit the key.
- `examples/service_slices`: the reader owns an `appends` channel that the
  writer publishes to on each append, relayed by the reader's `GET /appended`
  event stream. `server.jl`'s optional fourth argument is now the other
  service's address, also for the writer. New guide: Service events.

## 0.1.293

- Long `choice_list(nv, url)` fields share a search index for each
  `choice_options` answer. Readers can type while the list loads and browse
  every match by scrolling or using the keyboard. The panel now contains
  nearby matches and controls needed for form state. Read the answer to
  enumerate all options. Single and multiple selections still submit in
  list order, including choices outside the visible results.

## 0.1.292

- Searchable tables (`sortable_table`, `master_detail_table`, and `render_table`)
  accept `search_text_url` (with `searchable=true`) to load extra per-row
  search text on demand on the first non-empty search query instead of embedding
  every row's full text in the initial HTML. Rows opt in with
  `data-htmxo-search-key` (and optionally `data-htmxo-search-rev` for in-place
  morph invalidation); `master_detail_table` stamps it via optional `search_key`
  (default `key`, skipping `nothing` and generated group rows, threaded through
  groupings, `group_rows_url`, and `update_rows`/`update_groups`) and
  `render_table` takes `search_key` (column `Symbol` or `row -> key`, required
  with `search_text_url`). The runtime sends one coalesced `POST` JSON request
  (`{"keys": [...]}`), caches `{key: text}` per table `id` and page path,
  augments visible cell text / `data-htmxo-search`, fetches minimal deltas for
  spliced, updated, lazy-loaded, or rev-changed rows, shows localized toolbar
  status and Retry controls (`TableTexts` `search_loading`, `search_failed`,
  `search_partial`, `search_retry` in `:en` and `:de`) without per-keystroke
  retry loops, warns on root-absolute URLs via `_MOUNT_URL_ATTRS`, and strips
  the URL and status element in static exports (`export_site`). Tables without
  `search_text_url` are unchanged.

## 0.1.291

- `ServiceStandby(launch; preload=[:SharedCore])` starts Julia and loads
  shared packages before an edit. Pass it as `launch` to `replace_service!`
  to activate the child after the build. The receipt separates preparation
  from activation. A changed project or shared source aborts activation.
  Close an unused standby with `close`. It also expires after an idle timeout.
- `precompile_routes!` and `precompile_service` now target the filled keywords,
  fresh or memoized call, and inferred response renderer of an ordinary
  request. Default selections in both functions and in `ServiceSlice` leave
  mounted routes from another package to that package's own workload.
  Explicit selections still compile them. No route body runs.
- The package workload exercises live service observations, manifest reads
  and replacement control requests on private loopback listeners when
  available.

## 0.1.290

- `OperationPolicy` accepts `grace_period` (non-negative finite seconds,
  default `0.25`, raised from the hard-coded `0.1` s): an `:auto` request
  waits up to `grace_period` seconds before deferring to a Treebars progress
  poller or direct-page load placeholder, and `_operation_grace_fetch` polls
  at 2 ms during the first second so operations finishing within grace answer
  promptly without waiting on a scaled poll interval. Existing 3-, 4- and
  6-argument positional `OperationPolicy` constructors keep working with the
  new default; prewarm requests and follow-up polls still use `0.0` s.
- `operation_stream_script()` now opens the page's first `EventSource`
  operation stream immediately in a microtask instead of waiting a fixed
  50 ms, eliminating the 50 ms idle delay before an operation that finished
  shortly after grace can deliver its result (and before early `send_ahead`
  parts arrive). The 50 ms gather timer stays only when adding newly arriving
  pollers to a stream that is already open, and when a stream closes without
  ending a still-present token.

## 0.1.289

- `ServiceRuntime(plan, name, app; operation_policy=OperationPolicy())` runs a
  browser's request to one of the slice's own routes under `operation_policy`,
  the same keyword and default as `route!`. Before, every request on a runtime
  blocked and the runtime refused the poll, page-load and preload markers with
  400, so a slow page left the tab blank until it was fully rendered, where the
  same app in one process answered with its shell and a load placeholder. Now a
  slow page answers with its shell and a `data-htmxo-operation-load`
  placeholder, a slow fragment or mutation answers with a poller, and their
  follow-up requests (`__htmxo_page_load`, `__htmxo_operation`, `__htmxo_poll`,
  `HX-Preloaded`) reach the runtime that started the operation, because they
  carry the page's own path and `ServiceFront` routes by path. A mutation's
  resume, a GET of its path with `__htmxo_verb`, reaches the slice's local
  router, as it reaches the resume-only GET in one process. Local and peer
  `dispatch` and requests a runtime forwards to a peer still block and refuse
  the markers: their caller buffers the answer. `operation_policy=:blocking`
  keeps every request blocking, as before. **Breaking** for a caller of
  `runtime(req)` that needs finished answers from the slice's own routes, such
  as an in-process comparator: a plain `@get` is memoized and may answer in the
  background too, so a read slower than the `:auto` grace answers a poller.
  Pass `operation_policy=:blocking` to such a runtime.
- `drain_service!(runtime)` also waits for the operations a browser's request
  started in the background to finish computing, so a replaced process does not
  stop a polled mutation midway. A poll that reaches the replacement re-runs a
  read and answers a mutation `OperationResultUnavailable`, as after a restart
  of an unsplit app.
- `serve(runtime)` still refuses `prestart=true` and `operation_stream=true`.

## 0.1.288

- `render_markdown` uses `sortable_table` for pipe tables in CommonMark
  strings, parsed CommonMark trees and Julia `Markdown.MD`. This includes
  tables in `SemanticProse`. A header over one column holds a
  `<button class="htmxo-sort-control">` with the header's markup, so Tab
  reaches it and Enter or Space sorts. Tables with at least six primary
  rows get a search field and live count. Search uses the page's `q`
  parameter, shared by searchable Markdown tables on the page. A
  column of dates or numbers sorts by value, through a `data-sort-value` on
  its cells (`30.11.2026`, `Nov 30, 2026`, `€1.2M`, `450k`, `2,5 Mio`), and a
  cell without a value (blank, or `TBD` in such a column) is marked
  `data-htmxo-missing` and sorts after the values in both directions. A
  table of 4 or more columns has the *Columns* menu, rows are striped, and
  the header stays in view. There is no CSV button. Empty and linked
  headers keep their click handler. Both dialects preserve alignment.
  Julia tables retain column spans and keep each paired detail row with
  its primary through sorting and filtering.
  The new buttons, toolbar and table classes change HTML and HXML.
  Markdown (`?plain`, `pdf_report`) keeps all authored rows without controls.
  Override `markdown_node` for `CommonMark.Table` for plain tables.
  The `Table` method now adds the controls after `TableCell` renders the cells.
- HXML shows the content of `html_only` and nothing of `markdown_only`, as
  HTML does. It printed either wrapper's Julia value as text before, so the
  HXML of a searchable `sortable_table` read `HtmlOnly(Node(:div, …))`.

## 0.1.287

- `ServiceSlice`, `service_manifest` and `ServicePlan` now declare file/vendor
  mounts (`mounts=["/vendor", "/docs"]`) and non-`@htmx` raw HTTP handlers
  (`handlers=["* /p/{slug}", "* /p/{slug}/**"]`, optionally guarded by
  `resources`) as pure plan data carried through manifests, JSON round-trips,
  and `service_topology`.
- `ServiceRuntime` attaches each slice's declared `mounts` from HTMXObjects'
  `vendorfiles`/`staticfiles`/`dynamicfiles` mount registry (refusing any
  declared mount not yet mounted) and binds its declared `handlers` from an
  explicit `handlers=[spec => f, ...]` table (one app-wide table may be passed
  in every process, and each runtime mounts only its own slice's declarations).
  Runtime-local `vendorfiles(runtime, ...)`, `staticfiles(runtime, ...)` and
  `dynamicfiles(runtime, ...)` overloads, together with the
  `ServiceRuntime(setup, plan, name, app; ...)` `do`-block constructor, mount
  runtime-private copies without modifying the process router or other
  runtimes. Both mounts and raw handlers run under runtime `middleware`,
  draining, provenance headers and bounded per-mount/per-template metrics,
  bypassing the `@htmx` blocking-poll guard so proxied HTMXObjects apps'
  polling and preload markers pass through. Construction warns once when
  process-global mounts or raw handlers remain unclaimed by any slice
  (`warn_unclaimed=false` silences it).
- `ServiceFront` routes declared file/vendor mounts (`<prefix>` and
  `<prefix>/**`) and declared raw HTTP handlers (`(method, template)`) to their
  claiming slice (non-`default` wins over `default`; ambiguous non-`default`
  owners are refused), preserving streaming bodies and WebSocket relay, and
  `mount_front_route!` / `mount_service_monitor!` refuse paths that shadow
  them.
- `route_handler!(method, path, handler)` is exported for registering non-`@htmx`
  raw HTTP handlers on the unsplit process router while recording them for
  unclaimed-handler diagnostics during slice migrations.

## 0.1.286

- `replace_service!(targets, name; launch, warm, ready, …)` replaces the
  process that serves one service and returns a receipt. `targets` are the
  callers to switch: a `ServiceFront` or `ServiceRuntime` in this process, or
  a `RemoteFront` (through the routes of `mount_front_admin!`) or
  `RemoteRuntime` in another. The phases build and start the candidate, wait
  for its announcement, warm it, check its observations, contract, manifest
  and `ready(candidate)`, switch every target, hand the service's tasks over
  (the old process stops them before the candidate starts them), drain the
  old process and ask it to exit. A failure up to the handover rolls back:
  the old process restarts its tasks, the targets switch back and the
  candidate stops. The receipt has the outcome, the failed phase and its
  error, seconds per phase, each target's switch status, the task handover,
  and the old and new processes.
- `ServiceLaunch(project, entry, role; args, env, julia_args, build, dir)`
  describes how to start a service process; `launch_service` starts one and
  returns a `LaunchedService` with its origin, generation, pid, log and
  start-up timings, or throws a `ServiceLaunchError` naming the phase and the
  log. `stop_service!` asks a launched process to drain and exit.
- `run_service(runtime; tasks)` is the body of a service process: it serves
  on an ephemeral port, announces itself to its launcher, starts its tasks
  (a replacement candidate waits for the handover), answers authenticated
  control requests at `/__htmxobjects/services/control`, and drains, stops
  its tasks and closes when asked to exit. That path is now reserved, like
  the observation and manifest paths.
- `examples/service_replace/` replaces a counter service, which owns a
  journal and runs a compactor task, behind a front while requests keep
  arriving.

## 0.1.285

- `ServiceFront(plan; default, targets, token, contract, …)` and
  `serve(front; port)` give the processes of a service plan one public
  address; the front needs the plan, not an application instance, and also
  takes a plan composed from service manifests. A request goes to the service
  whose public routes include its route, matched on the raw path with the
  application's own templates. A request no route matches goes to `default`,
  which answers 404; a path requested with another method goes to the service
  of that path, which answers 405. Request and response
  bodies, event streams and WebSocket messages stream through; the front
  gzips an `@sse` stream itself, so one it ends while draining stays complete.
  End-to-end headers and trailers pass unchanged. The client address is
  appended to `X-Forwarded-For`; `X-Forwarded-Proto` and `-Host` are added
  only when absent (`forwarded_defaults=false` turns that off). A hop header
  refuses a request that loops back with 508.
- The front's own answers are refusals: a `STATUS: <status>` body and the
  headers `X-HTMXO-Front-Status` and `X-HTMXO-Front-Outcome` (`known-clean`
  with 503, `unknown` with 502). A request is retried only when its connection
  failed and its service's target was switched meanwhile.
- Three policies decide from the front's own counts: `read_bounds(req)`
  returns `ReadBound(after; cap, every, extend, status)`s (none by default),
  `admit(req, activity)` refuses a request before forwarding it, and
  `refusal(req, status, outcome, observations)` writes a refusal's body.
  `front_activity` and `front_observations` expose the first-byte waits, the
  last response head and the last byte from any service.
- `switch_front_target!`, `drain_front_target!` and `front_target` move one
  service to a new process with the checks, refusals and generation pinning of
  `switch_service_peer!`, which now shares their code; `mount_front_admin!`
  offers them as authenticated routes. `drain_front!` prepares the front's own
  replacement. `mount_front_route!` answers a literal path on the front, and
  `mount_front_monitor!` mounts a monitor page. Reading a service's
  observations (to check a switch's candidate or for the monitor) sends the
  asking request's `identity_headers`, so the services' middleware admits it.
- A `@ws` body called without a request ends quietly again; 0.1.281 made it
  throw a `MethodError`.
- `examples/service_slices/front.jl` runs a front before the example's writer
  and reader. The reader gains `progress` (`@sse`), `calibrated` (`@ws`) and
  `note` routes.

## 0.1.284

- A service can run background tasks that write no shared resource: local
  tasks, declared by bare name (`ServiceSlice(...; tasks=[:watchdog,
  :compactor => :journal])`, or `name => nothing`), in slices and manifests
  alike. A service that owns nothing may declare them, and several services
  may declare the same local task: each runs its own copy under that name, and
  the monitor shows one row per service. A task on a resource still belongs to
  one service of a plan, and one name cannot be both. Observation snapshots
  and manifests record a local task's `resource` as `nothing` (JSON `null`).
- `service_owns(runtime, resource)` answers ownership for the runtime's own
  service.
- `default_service_runtime!(runtime)` registers the process's runtime, and
  `default_service_runtime()` returns it (`nothing` until set), so code that
  runs outside any request asks `service_owns(default_service_runtime(),
  resource)` without a runtime passed to it. `service_owns(nothing, resource)`
  is an error naming the missing registration.

## 0.1.283

- A service starts the background tasks it owns, and no others.
  `start_service_tasks!(runtime, [name => f, …])` starts each task the
  runtime's slice declares (`ServiceSlice(...; tasks=[name => resource])` or a
  manifest's `tasks`) as its own task running `f()`. Every process can pass
  the same table; one refuses a declared task without an implementation, a
  name no service of the plan declares, and a second start of a running task.
  Starting is separate from `serve`, so a standby process can warm without
  starting writers.
- `stop_service_tasks!(runtime; timeout)` asks the runtime's tasks to stop and
  returns `true` once none runs. Stopping is cooperative: inside a task,
  `service_task_sleep(seconds)` returns `false` as soon as a stop is requested
  (`while service_task_sleep(interval) … end`), and `service_task_stopping()`
  answers without waiting.
- Observation snapshots list each declared task's state (`declared`,
  `running`, `stopping`, `stopped`, `finished`, `failed`), its start and end
  times, number of starts and error; the services monitor page shows them. A
  task that throws is logged and stays `failed`.
- A task name now belongs to one service of a plan: `service_plan` refuses two
  services declaring the same task name, from slices or from manifests.

## 0.1.282

- A service slice can be built from its own package. `service_manifest(Root;
  name, routes, internal, forwards, owns, resources, tasks, streams)` describes
  one service as a `ServiceManifest`: every route it executes (verb, path
  template, kind `:http`/`:ws`/`:sse`/`:stream`, public or internal, the
  resources it touches), the peer routes it forwards to (`"GET /assess"`,
  optionally `=> :writer`), its owned resources and background tasks, the
  HTMXObjects version, and a SHA-256 contract hash of that interface.
  `write_service_manifest` and `read_service_manifest` store it as JSON; a file
  whose content no longer matches its hash is refused. A manifest refuses an
  internal `@ws` or `@sse` route, as `service_plan` does.
- `service_plan(manifests; resources)` composes the manifests of several
  packages without loading their code. It refuses duplicate services, two
  definitions of one route, templates the router cannot tell apart, a mutation
  executing in two services, resources with no owner or two owners, a
  non-owner executing a resource's route, and forwards that resolve to no
  service or to several. Such a plan has `root === nothing`; `ServiceRuntime`
  runs it with an instance of the service's own root and refuses a root whose
  routes no longer match its manifest.
- `service_manifest(plan, name)` derives the same manifest from a single-root
  plan, so an application can run a slice from its whole package and move it
  into its own package later. `ServiceSlice(...; tasks=[name => resource])`
  declares background tasks on an owned resource.
- A running service answers authenticated peers with its manifest at
  `/__htmxobjects/services/manifest`; `service_manifest(runtime; peer, origin)`
  reads it, and observation snapshots carry its `manifest` contract hash.
- `precompile_service(Root, manifest)` is the compile half of a service
  package's PrecompileTools workload: it checks the manifest against `Root` and
  compiles every executed route without running a body.
  `service_warm_routes(Root, manifest)` selects the public `GET` routes that
  touch no declared resource, for `prewarm_routes!` once the service listens.
- `examples/service_packages/` has a shared-core package and two service
  packages; each process loads only its own package, and editing one service
  package leaves the other and the shared core built.

## 0.1.281

- A service slice serves its own `@ws` and `@sse` routes and streamed Markdown
  answers. List them in the slice's public `routes` (or `compile`);
  `service_plan` no longer refuses them there, and still refuses them as
  `internal` operations or forwarding boundaries, because calls between
  services stay buffered. On a `ServiceRuntime` they run under its middleware
  and statistics: a finished `@ws` session counts as status 101, and a stream
  route's latency is the length of its sessions. An event stream or streamed
  answer carries the runtime's `X-HTMXO-Service-Generation` and `X-Request-ID`
  on the head it writes. `service_observations` snapshots add `streams`, the
  open `@ws` sessions and `@sse` streams, and the monitor shows them.
- `drain_service!(runtime; timeout, stream_grace=min(5, timeout))` refuses new
  stream connections at once and gives open `@ws` sessions and `@sse` streams
  `stream_grace` seconds to end. Then it ends each one: a WebSocket gets close
  code 1001 (Going Away), and an event stream ends without the `close` event,
  so the browser reconnects. Buffered requests and streamed answers are still
  never cut.

## 0.1.280

- A warm browser navigation (`prewarm_routes!(...; operations=true)` and
  `prewarm_workload!(...; operations=true)`) also sends each control refresh
  the page draws, as the page sends it after an edit: every refreshable
  shared context control of `semantic_app`, its `@help` note, and a tab
  form's controls. Each carries the values its `hx-include` sends; a
  mutation carrying the control receives them as a form body. A refresh
  never runs its operation. The navigation's rows include one `:form` row
  per refresh, and an unexpected error in one fails `prewarm_workload!`.
  A process warmed this way has these requests compiled before a reader's
  first edit; a value that takes a branch the page's values did not, such as
  the first checked box, still compiles that branch. `browser=false` sends
  none.

- A `semantic_app` page compiles less before it is warm: its renderer reads
  every route parameter, the fields of a `Records` card included, through one
  concrete type, so each of its helpers compiles once per app instead of once
  for each parameter's descriptor type. In one app with eleven parameters,
  four of them the fields of its record cards, a cold page compiled 688
  statements instead of 976, and the first refreshes of its controls 25
  instead of 56. `semantic_descriptor` and `reflect` still return NamedTuples.

## 0.1.279

- In `semantic_app`, a shared control whose `@help` text reads another shared
  input keeps its field when that input changes: only the help text under it
  is drawn again, so the reader's focus, selection and a value being typed
  there stay. Before, the whole control was drawn again (web-sim's `dose_mg`,
  whose help reads the scenario cards). A control whose options, relevance,
  default or resets read that input is still drawn again whole. A result no
  longer waits for a help text's request.

## 0.1.278

- `ServiceRuntime` now supports live peer-generation switching without
  recreating the caller runtime or resetting its generation ID, `RootProvider`
  cache, operation metrics, mounted monitor routes or unrelated peers.
  `switch_service_peer!(runtime, peer, origin; ...)` validates the candidate's
  HTTP origin, authenticated `service_observations` (token, contract, slice
  name, `accepting == true` and optional `candidate_generation`) and optional
  application `ready(candidate)` probes outside `runtime.lock` without
  affecting live traffic or metrics, then atomically compare-and-swaps `peer`
  (guarded by `expected_generation`/`expected_origin`) and pins the new target
  to its verified generation. `drain_service_peer!(runtime, peer; ...)` waits
  for caller-side leased calls on superseded generation(s)—including requests
  selected before the switch that have not yet reached the old worker—to
  complete before the supervisor drains the old process. `service_peer(runtime,
  peer)` inspects the active target and any still-draining superseded targets
  (bounded to live in-flight calls). `_service_forward` enforces
  `X-HTMXO-Service-Generation` on pinned targets (502 on mismatch), `503`
  draining and observation responses stamp `X-HTMXO-Service-Generation`, and
  `service_observations` / `service_topology_view` report pinned peer
  generations and draining call counts. Existing unpinned `endpoints` stay
  backward-compatible, including same-port restarts.

## 0.1.277

- Reopening a `semantic_app` tab after its inputs change immediately dims
  the old result and announces that it shows previous settings. The label
  stays until the result or its progress replaces it. Use `error_texts`
  to customize `updating_previous` and `previous_settings`. Returning to
  unchanged inputs still needs no request.

## 0.1.276

- In `semantic_app(...; presentation=:tabs)`, opening a tab by click, tap,
  Enter or Space requests a new or changed server result on the next browser
  turn once it comes into view. Scrolling to a result still waits 300 ms.
  Moving focus or revisiting an unchanged result sends no request.

## 0.1.275

- When a shared setting changes, checked `Records` keep unchanged inputs,
  focus, selection and scroll position through validation. A draft typed
  during the request stays in the field until committed. Server results
  and the page address still follow the last committed values.

## 0.1.274

- When a shared input's `@help` reads its own value, committing an edit in
  `semantic_app` updates the description in place. The input, its keyboard
  focus and its link to the help text stay intact.

## 0.1.273

- When you Tab from a field to a glossary link and `semantic_app` redraws
  the form, the link keeps keyboard focus without scrolling. Even if several
  `Records` cards link to the same term, the next Tab continues in that card.

## 0.1.272

- **Breaking:** In `to_markdown_string`, Markdown responses and reports, a
  bare numeric array keeps its separators and rows. For example, `[1.25, 2.5]`
  used to read as `1.252.5`. Use `h.div(xs)` to join the values deliberately.
  Mixed page content still renders as siblings.
- Plain text, scalars and groups of page elements render and record even
  when HTMX provides Markdown display only for its nodes and node arrays.
  Values with their own Markdown renderer keep it.

## 0.1.271

- When a page loads `code_editor_assets()` in its head, `code_editor` now
  waits for its textarea, editor host and diagnostics area before starting
  CodeMirror. This prevents a startup error when the browser receives the
  editor in pieces. The textarea stays usable until the editor is ready,
  and CodeMirror picks up any edits made there.

## 0.1.270

- Following the same `gallery_grid` link again reveals its card or section
  below the toolbar even after a search, tag filter or page change hides it.
  If the target is still visible, following the same link keeps the filters.
  Neither repeat adds a history entry.

## 0.1.269

- `master_detail_table` accepts `ColumnIndex(i)` as a one-based
  `group_summary` target. Two columns can show the same heading and carry
  different summaries. A bare number still names a heading with that text.
- Group rows and leaf copies keep distinct IDs for labels such as `A/B`,
  `A B` and `A--B`, including after browser regrouping and row updates.
  Generated IDs and group selection keys can change. Displayed labels,
  callback paths and submitted values stay the same.

## 0.1.268

- `render_markdown(::Markdown.MD)` pairs a full-width detail only with
  the primary directly above it. A blank row stays independent and breaks
  the pair. Rendering identical tables separately gives them distinct row
  IDs without formatting the document. These generated IDs also appear in
  HXML and can change on each render.

## 0.1.267

- The default `semantic_app(…; presentation=:tabs)` layout leaves the page's
  `<main>` landmark to the shell. With a sidebar, the wrapper around the
  tabset is now a `<div>` with the same content ID. A page using `pico_page`
  can embed several apps without nesting landmarks. If you supply your own
  shell, put its single `<main>` around the page content.

## 0.1.266

- In `report_view(web, paper)`, a root's `__glossary__`, `link_terms` and
  `glossary_terms` now see the web content. A table keeps its column help and
  caption links when given a different layout for a report. The paper view
  stays as supplied, and web-only uses leave later report links intact.

## 0.1.265

- `render_markdown` and `markdown_parser` read a pipe-table cell's `\|` as a
  literal `|` inside code spans and math too, as GFM specifies (spec 0.29,
  example 200). Before, a code span kept the backslash, so a cell's
  `` `(1 \| g)` `` rendered the code `(1 \| g)` instead of `(1 | g)`, and a
  cell's `$|x|$` came back from its Markdown projection (`$\|x\|$`) as the
  TeX norm `\|x\|`. The parser's tree now carries GFM's literal, so every
  renderer sees it; text outside tables, and an escaped backslash before a
  pipe (`\\|`), are unchanged. A norm in a table cell is written `\Vert`.

## 0.1.264

- A pipe table that `render_markdown` renders from Markdown text or a
  CommonMark tree, and so a `SemanticProse` table, sorts by its header cells,
  as the stack's other tables and a Julia-dialect table
  (`render_markdown(::Markdown.MD)`) do. The table is marked
  `htmxo-sortable-table`, and each header cell carries the same guarded
  `sortTable` handler and `u-pointer` class as a Julia-dialect header, so it
  sorts on a page that loads the table runtime (the `htmx` shell does). A blank
  cell stays a cell of its own, so the values after it keep their columns. The
  Markdown and PDF output is unchanged. HTML that a caller matched exactly now
  carries the class and the handler, and HXML names the two classes as view
  styles, as a Julia-dialect table's does. A renderer that overrides
  `markdown_node` for `CommonMark.Table` and `CommonMark.TableCell` keeps its
  tables plain.

## 0.1.263

- `render_markdown`, `markdown_parser` and `SemanticProse` generate heading
  identifiers with CommonMark's `AutoIdentifierRule` by default. Rendering
  preserves heading IDs from caller-supplied parser rules and parsed trees,
  so section links reach their targets. Duplicate counters belong to each
  parsed document; explicit compatibility anchors retain their authored IDs.

## 0.1.262

- Interactive requests and route operations wait in a shared queue until a
  thread other than thread 1 can start them. A thread held by a blocking call
  or a computation that does not yield no longer receives new requests while
  other request threads can run. Yielding long polls do not count as CPU load.
  Started tasks remain on their thread, and the default pool and single-thread
  fallbacks keep Julia's normal scheduling.

## 0.1.261

- A `Records` card field declared with `@resets(name) = source` follows its
  default again, in each card, when its source changes, as an input outside a
  list does. Before, a card field's inputs carried no `data-htmxo-resets`, so a
  card kept the value it had: once the reader switched the fit, a card's
  indication stayed "Other", a value the new fit does not offer, and every view
  answered `Invalid value for parameter scenarios.1.indication` (snag
  `records-card-fie-bb12c474`, Bruno web-sim). A shared source (an input outside
  the list) returns the field to its default in every card; another field of
  the same record returns it in that card only. The cards are then drawn again
  with the values the results use, in a list without `check` too. An edit of a
  field that names no source, and an explicit value in an opened address, stay.

## 0.1.260

- Under `htmx(...; scripts=:after_paint)`, Treebars' client script runs once
  the page shows any Treebars markup: a progress tree (`.treebar-node`), a
  board, a poller, or a `.treebar-ws-frame`, the frame a page draws a
  browser-side snapshot into with Treebars' `treebarRender`. It still also
  runs with htmx. Before, only a board, a poller or htmx loaded it,
  so on a page without htmx attributes a tree's running clocks never ticked,
  and a page that calls `treebarRender` inside `htmxoReady` found it undefined
  (snag `attempted-to-ena-d4aeb944`, user decision `04jzb0u`).
- A static export (`StaticExport`, `static_transform`, `record!`,
  `export_site`) leaves out the five runtime scripts that drive a live server's
  operation pollers, which `treebars_assets=true` adds beside Treebars' own
  stylesheet and script: `live_refresh`, `auto_terminal`, `mutation_poll`,
  `operation_stream` and `sent_ahead` (63 KB, 21 KB gzipped). An export answers
  every operation blocking, so its pages hold no poller. They are left out
  inline, linked and on an after-paint page, and `export_site` writes no file
  for them. A static site keeps the default `treebars_assets=true` and carries
  Treebars' stylesheet and script only. Live pages are unchanged.

## 0.1.259

- A warm-up through `dispatch` now covers an app's first served request.
  `dispatch` builds the request type `serve` hands a route: on HTTP.jl 2,
  `HTTP.Request{HTTP.EmptyBody}` for a request without a body (before, always
  `HTTP.Request{HTTP.BytesBody{Vector{UInt8}}}`, which `serve` builds only for a
  request with a body). A route is compiled once per request type, so the first
  bodyless request a server received compiled the route's whole path again.
- HTMXObjects' package image holds `serve`'s own request path: HTTP.jl's
  connection task for the handler `serve` builds with its default settings, the
  access log, the runtime tracker, compression, framing and the response write,
  for requests with and without a body. Its precompile workload sends five
  requests to a loopback server on a private router and puts back everything
  it changed. Two things still compile on an app's first served request: its
  own `serve` middleware, and HTMXObjects code that packages the app loads
  after HTMXObjects invalidate. `prewarm_routes!(base, ["/"])` once the server
  listens warms both.
- Measured on Julia 1.10 and HTTP.jl 2.17.1, one thread, warmed through
  `dispatch` (snag `first-http-reque-91aceff0`). A two-route app's first served
  `GET /` took 4.8 s, of which the access log showed 1.6 s; it now takes
  0.07 s, as a repeated request does. The reporter's Recipes app took 8.2 s
  (3.3 s logged) and now takes 1.7 s (0.15 s logged), the rest compiling code
  its other packages invalidate; with `prewarm_routes!(base, ["/"])` after its
  warm-up (1.9 s at startup) it took 0.13 s.

## 0.1.258

- A page can paint before its scripts run: `htmx(...; scripts=:after_paint)`
  (and `pico_page`, which forwards it). The head keeps its stylesheets and an
  inline loader; every script that held the first paint (htmx and its
  extensions, hyperscript, the runtime's script blocks, `extra_head` scripts)
  waits in `<template id="htmxo-scripts">` and runs once the page has painted,
  in order and as in a parsed head. A runtime script runs only once the page
  shows what uses it (a table, a tabset, math, code, a component), then or
  after a later swap; htmx and the blocks acting on its requests run once the
  page shows an `hx-*` attribute; an app's own script marked
  `data-htmxo-uses="<selector>"` likewise runs once the page shows a match.
  Measured on a static dashboard (snag
  `static-page-head-9be07279`) at 400 kbit/s and a 400 ms round trip: first
  paint 16.1 s → 2.3 s, the HTML and stylesheets alone; its chart 16.1 s →
  13.9 s; 60 → 30 requests, 694 → 551 KB.
  The default `scripts=:blocking` is unchanged.
- `htmxoReady(fn)` calls `fn` once every script the page's content uses has
  run; every shell defines it, so page code reads the same in either mode (a
  new `ready` runtime block, one more `<script>` in a default page's head).
- A `tabset` whose script runs late opens its tabs from the start and hands
  them to `tabset_script` when it has run, which restores the keyboard's tab
  stop and the URL's tab unless the reader opened another one meanwhile. A
  `card_deck` with `assets=false` likewise waits for `card_deck_script`
  instead of warning that it is missing.
- A static export of such a page keeps when each script runs:
  `StaticExport()` puts a linked runtime block back inline inside the
  template, with its marks.
- An offline bundle (`export_site(...; offline)`, `offline_site`) registers
  its service worker once the page has loaded and its scripts have run, not
  while the head parses, so the precache no longer competes with the first
  visit (co-report on the same snag: 1.0 to 3.2 s at 400 kbit/s).

## 0.1.257

- A table filled through row updates in place of stand-in rows ends with the
  column widths a fresh load of its rows gives. A row marked
  `data-htmxo-provisional` (in a `master_detail_table`,
  `master_attrs = r -> ready(r) ? (;) : (data_htmxo_provisional = "",)`)
  stands in for a row still on its way, such as one a slow route sends ahead
  with `send_ahead(() -> master_detail_table(...; update_rows=key))`. Stand-ins
  size the columns only while the table holds no other row, and a row update
  that replaces or removes stand-ins sizes the columns again, once for all the
  updates applied together and before the browser paints them; an update of
  any other row still moves no column. Before, the columns kept the widths
  measured over the stand-ins: in a 129-recipe index whose rows all started as
  an address and "⏳ wird gelesen …", 268 of 774 cells of the filled table ran
  past their column, and the app reloaded the whole table after each read to
  fix them (snag `placeholder-rows-b9ae166f`). A table sized again while it is
  not shown (a closed tab) is sized when it shows.

## 0.1.256

- An open detail of a table wider than its column is read where the table
  sits. Such a table scrolls in its own box (`data-htmxo-width="wide"`), and a
  `master_detail_table` detail's content, eager or lazy, now takes the box's
  visible width instead of the whole table's and stays at the box's start
  while the columns scroll sideways, so its text wraps at the box's edge and a
  table in it wider than that scrolls in a box of its own. Before, the detail
  was as wide as all the columns together: in an 888 px box a 1258 px table's
  cooking steps were cut mid-word at the box's edge, and the reader scrolled
  the table sideways and back for each line. A table that fits its column is
  unchanged. The table runtime measures the box's visible width less the
  detail cell's inline padding (`--htmxo-detail-box-w`, `--htmxo-detail-box-start`
  on the `.table-wrap`).
  **Changed:** a block other than a table that is wider than the box (a
  fixed-width chart or image) moves with the detail, so the table's scroll no
  longer reaches its far side: give it its own scroll box (`overflow-x: auto`),
  as the docs already ask of a block wider than its column.

## 0.1.255

- A row marked `data-htmxo-live` keeps its detail row beside it, and a slow
  refresh of it leaves nothing behind. A live refresh's progress reporter
  joins the page when a refresh diverts into it and leaves once the refresh is
  over, so a page at rest holds none; it was a hidden `div` put after every
  marked element at page load. A table row's reporter is a row of its own
  (`<tr class="htmxo-live-reporter">`), one cell spanning the row's columns,
  after the row and its `detail-<key>` row, so in a `master_detail_table` whose
  master rows are marked (`master_attrs = _ -> (data_htmxo_live = "",)`) the
  progress of a row's slow action (`hx-target = "closest tr"`) shows at the
  table's width while the row keeps its cells. The table runtime keeps that row
  with its row: sorting moves it along, the search hides it with its row, the
  CSV leaves it out, and a row update (`update_rows`) places rows past it and
  removes it with a row that leaves. When the action answers with the rows
  alone, its reporter leaves as they land; it stayed on the page as an empty
  strip under the rows. Before, every marked master had a hidden `div` between
  it and its detail row, and a row update placed rows after a master with its
  detail still to come (snag `live-reporter-br-4331f0a6`).

## 0.1.254

- A table's row updates sent ahead by a running read now fill the table as
  they arrive. A part `send_ahead(() -> master_detail_table(...; update_rows=key))`
  replaces that row in its table, wherever the table is on the page, as the
  same update in an htmx answer does, and the rest of the part lands above the
  progress tree as before. Before, the update sat in the parts region inert,
  and the table changed only when the route's finished answer arrived. A part
  of row updates alone puts nothing above the progress tree, and beside a
  result already on the screen (a `data-htmxo-live` refresh) it does not
  replace that result, whose rows it may be updating. A row update that fails
  in a part is logged to the console, as a part that fails to land is.

## 0.1.253

- Back from the entry a link to an `#id` made, to an entry htmx made
  (`hx-push-url`), keeps the page as it is and shows the tab that entry's
  address names. Before, htmx restored the page: from its snapshot, or, where
  a tab had been picked on the link's entry since (a glossary term that opened
  its tab), fetched anew and shown on its first tab, with every map and table
  rebuilt. `url_anchor_script` stamps each history entry with the page content
  it shows and lets htmx restore only an entry whose content the page no longer
  shows. A page htmx restores on Back or Forward now shows the tab its address
  names, from its snapshot or fetched anew (`tabset_script`).

## 0.1.252

- A searchable table finds a name however its accents and joins are typed.
  The search of `sortable_table`, `master_detail_table` and `tree_table`
  (`searchable=true`) matches every word typed, in any order, ignoring case,
  accents (`uele` finds Bas-Uélé, `equateur` Équateur, `strasse` Straße) and a
  hyphen or apostrophe between two letters (`nord kivu`, `kivu nord` and
  `nordkivu` find Nord-Kivu, `ndjili` finds N’Djili). In a tree a word may
  stand in the row or an ancestor, so `kivu beni` finds Beni under Nord-Kivu.
  It was one case-insensitive phrase: `uele` and `nord kivu` found nothing.
  A hyphen before a digit is still a minus sign (`-0,42` finds `−0,42`, not
  `0,42`). `card_deck`'s search, which already matched words ignoring accents,
  ignores a hyphen or apostrophe inside a name too.
  **For predicates:** an `htmxoTableFilter` predicate's `ctx` gains `words`
  (the query's folded words) and `folded` (the row's folded search text);
  `ctx.text` and `ctx.query` are unchanged, so a regular-expression mode that
  tests `ctx.input` against `ctx.text` keeps matching accented text.
  **Changed results:** a query of several words now also finds rows where the
  words stand apart or in another order.

## 0.1.251

- A link to an element in a hidden panel of a `tabset`, such as a glossary
  term whose entry sits in a glossary on another tab, opens that tab, and the
  tab of each tabset around it, as a click on the tab does, and lands on the
  element; so does a page opened at such an `#id`. Before, the link did
  nothing visible and cost a Back press. The tab is written into the address
  of the link's own history entry (no extra entry), and Back and Forward
  between a page's entries now show the tabs their addresses name, so Back
  returns to the tab the reader was on. A reload, Back or Forward keeps the
  tab its address names. `url_anchor_script` does this through
  `window.htmxoTabReveal(element, landing)`, which `tabset_script` provides.

## 0.1.250

- An offline bundle says what it can do. `offline_status()` is a line that
  stays empty until the service worker has cached every file of the bundle,
  then reads "Saved for offline use", and reads "Offline: showing the saved
  copy" while the browser is offline or once anything on the page came from
  the saved copy (the worker `offline_site` writes now tells the page when it
  answers from its copy). `offline_texts(locale; saved, offline)` replaces
  its words.
- `install_button` shows one line of help where the browser installs apps
  from its own menu and never offers a prompt: "To install: tap Share, then
  “Add to Home Screen”." on an iPhone or iPad (also in desktop view), "To
  install: choose File › Add to Dock." in Safari 17+ on a Mac, the browser's
  menu on Android without a prompt, and "open this page in Chrome, Edge or
  Safari" where the browser cannot install apps. Nothing shows where the page
  already runs installed, has no manifest, or is a `file:` URL; Chrome and
  Edge keep the button. `help=false` leaves the line out, and
  `install_texts(locale; label, ios, mac_safari, android, other)` replaces its
  words. Both components write in the page's language (`:en`, `:de`).
  **Changed markup:** the button's script now reads its elements from the
  enclosing `span.htmxo-install`.
- `offline_site`'s `icon` takes `path => purpose` pairs beside plain paths:
  `icon=["icon-512.png", "icon-512-maskable.png" => :maskable]` writes
  `"purpose": "maskable"` into that icon's manifest entry, so an Android
  launcher draws it full-bleed in its own shape. `:any`, `:maskable`,
  `:monochrome`, or a tuple of them; an icon without one is written as
  before.

## 0.1.249

- A caption's title can be its figure's heading, so a reader who moves through
  a page by its headings (a screen reader's usual way) reaches each figure:
  `CaptionSpec(; title, short, long, heading=3)` writes the title as
  `<h3 class="caption-title">` inside the `<figcaption>`, in every caption
  path (`render_caption`, `with_caption`, the `caption=` of `render_table`,
  `sortable_table` and `master_detail_table`, and AlgebraOfVega's
  `with_plot_caption`, which passes the spec on). It looks as the bold title
  did, with `" — "` and `short` after it on its line (`caption_style`), and in a
  `numbered` document the heading starts with "Figure 1:". `heading=nothing`,
  the default, keeps the title plain bold text; a caption without a title
  makes no heading; a level outside 1–6 throws an `ArgumentError`. Markdown,
  plain text and the `pdf_report` PDF are unchanged: the caption stays one
  `**Title** — short` paragraph.

## 0.1.248

- Tree tables say which row a ▸/▾ control opens, the search count says what
  it counts, and a captioned table is named by its caption.
  - **Branch names:** a branch whose label holds a link or another control,
    or whose first cell is a group summary, has a ▸/▾ button of its own. That
    button is now named after its row, "Toggle child rows of Ituri" (German
    "Unterzeilen von Ituri ein- oder ausblenden"), from the new `TableTexts`
    text `toggle_children_of` with `{name}`; its open state stays in
    `aria-expanded`. A row without label text keeps `toggle_children`
    ("Toggle child rows"). Group rows the browser builds in a regroup are
    named the same way. Before, every such button was "Toggle child rows".
  - **Count wording:** the default count reads "{shown} of {total} rows
    match" (German "{shown} von {total} Zeilen gefunden") instead of "rows
    shown" / "Zeilen angezeigt", since its number counts the items the search
    keeps, open or not. When some of them sit in collapsed groups or branches,
    the line adds how many after " · ", from the new text `count_collapsed`
    ("{count} in collapsed groups", German "{count} in eingeklappten
    Gruppen"): "78 of 78 rows match · 77 in collapsed groups". An app's own
    `count` text keeps its words and gets the note too. The
    `htmxo:table-filtered` event's `detail` gains `collapsed`; a listener may
    set it to 0 to leave the note out.
  - **Table names:** a table with a `caption` carries `aria-label` with the
    caption's title (else its short text), so a screen reader lists it by
    name; a `<figcaption>` names only the figure around it. An `aria_label`
    or `aria_labelledby` the caller passes wins, and `aria_label="…"` names a
    table without a caption.
  - **Changed markup:** a test that matched "rows shown" / "Zeilen
    angezeigt", a branch's `aria-label="Toggle child rows"`, or a captioned
    table's `<table …>` tag verbatim now sees the new words and `aria-label`.

## 0.1.247

- A caption's "More" toggle is named after its figure for screen readers:
  `render_caption` (so `with_caption` and every captioned table) writes
  `<summary aria-label="More: Weekly cases">More</summary>`, the toggle's word
  from `texts=`, `": "` and the caption's title, else its `short` summary. A
  page of captioned figures no longer lists one "More" per figure with nothing
  to tell them apart (WCAG 2.4.6, 4.1.2). The visible word, the Markdown and
  a caption with neither title nor summary are unchanged; the name starts with
  the visible word, so voice control still finds it. AlgebraOfVega names a
  captioned plot's other controls by the same rule ("Export: Weekly cases").
  **Changed markup:** a test that matched `<summary>More</summary>` verbatim
  now matches `>More</summary>`.

## 0.1.246

- A static bundle can be installed as an app and keep working without a
  network. `export_site(dir; pages, offline=(; name, icon, theme_color, …))`
  does it for the exported site, and `offline_site(dir; name, …)` for a
  bundle a build script wrote with `htmx(...; assets="vendor")` and
  `copy_vendorfiles`. Both write `manifest.webmanifest`, a service worker
  `sw.js` built on Workbox 7.4.1 (vendored and pinned like htmx, in
  `workbox/`), and its registration in every page, relative to the page's
  folder, so the bundle also works from a GitHub Pages project path.
  - **Updates:** the worker caches every file of the bundle on install, each
    with a revision (a SHA-256 prefix of its bytes), so a rebuild fetches
    only the changed files.
  - **What is cached:** KaTeX is cached only when a page or fragment shows
    math, and then only its `woff2` fonts. Of PrismJS's grammars, only those
    of the languages the code elements name are cached, with the grammars
    they build on.
  - **Online and offline:** an online visit gets pages, fragments and data
    from the network. When the network fails, or has not answered within
    3 s, this build's cached copy answers. A file linked with a version
    query (`?v=…`) comes straight from the cache.
  - **Refused:** a page that loads a library from another site
    (`assets=:cdn`).
- `install_button(label)`: a button, hidden until the browser offers to
  install the page as an app, that opens the browser's install prompt.

## 0.1.245

- Browser scripts can now format intervals and single numbers with the exact
  rules of `format_interval` and `format_number`: every `htmx()` page shell
  (and `master_detail_js()` / `sortable_table_js()`) exposes the globals
  `htmxoFormatInterval(estimate, lower, upper, options)`,
  `htmxoFormatNumber(x, options)`, and `htmxoTableTexts(source, overrides)`.
  Options match the Julia keyword names (`texts`, `width_digits`, `log`,
  `digits`, `sigdigits`, `max_sigdigits`, `compact`, `percent`), with
  `compact` on by default for intervals and off for single numbers. Both `:en`
  and `:de` formatting texts are embedded from `_TABLE_TEXT_LOCALES`: when
  `options.texts` is omitted, the language follows the page's `<html lang>`
  (`de` / `de-*` → German, else English); passing `'en'`, `'de'`, a DOM
  element inside a table (resolved via `htmxoTexts(el)`), or a custom/partial
  overrides object overrides it.

## 0.1.244

- `send_ahead(content; keep=true)` keeps a part of a route's answer: the
  answer is the kept parts, in the order they were kept, followed by what the
  route returns. A Markdown or plain-text read (`?plain`, `?markdown`,
  `Accept: text/markdown`) through `serve` gets each part the moment it is
  kept, in one chunked response, so a `curl` reader sees the cheap lines of a
  slow route at once:

  ```julia
  @get retire_check() = begin
      send_ahead(cheap_lines(id); keep=true)   # written at once
      slow_lines(id)                            # written when it is ready
  end
  ```

  Each part is rendered as a returned value is, in the format the request
  asked for, and parts are joined by one blank line. The status (200) and
  headers go out with the first part; with `serve(; compress=true)` and a
  client that admits gzip, the parts go through one gzip stream flushed after
  each part. A failure before the first part is the ordinary error answer with
  its status. A failure after it is recorded in the error log, its rendering
  is written as the last part, and the response is left without its
  terminating chunk (and gzip trailer), so the reader can tell the answer is
  incomplete (`curl` exits 18). Every reader that does not stream (an HTML
  read, an htmx swap, `dispatch`, static export and recording) gets
  the same answer whole; a browser's poller shows kept parts while the route
  runs, as it shows parts sent ahead. A memoized route keeps its parts with
  its value. A part can be kept from a helper, from a task the route waits
  for, and from a `@queued` route's worker process. Outside a route
  computation, after its route answered, or before a finished response
  (`HTTP.Response`, `MIMEResponse`, `HXResponse`, `JSONResponse`), a kept
  part is an `ArgumentError`. Routes that keep nothing answer as before, byte
  for byte.
- The `serve` docstring no longer says a streamed `IO` body keeps HTTP.jl's
  framing: HTTP.jl 2 refuses an `IO` body (the route answers 500); a raw
  streamed body there is an `HTTP.CallbackBody`.

  Snag `streamed-plain-t-d79feb34` from Claude:remote-agents (the KB's
  `retire_check?plain=1`), the user's pick on decision `1clw4yg`, following
  the principles `kb-fragments` and `htmxo-send-ahead-default`.

## 0.1.243

- Large numbers in the unit of their size: `76k`, `1.7M`, `2.3B`, `1.2T` in
  English and `76 Tsd.`, `1,7 Mio.`, `2,3 Mrd.`, `1,2 Bio.` in German (a
  no-break space before the unit). The unit is chosen again after rounding
  (999,700 is `1.0M`). It is used from 10,000 up and below 10¹⁵, where a power
  of ten takes over as before. Only the decimal point moves: the digits a
  number would keep in full are the digits it keeps in its unit, so an
  interval's `digits = 0` writes 9,800 (7,400–12,800) as `9.800k (7.400–12.800k)`.
  - **Intervals are compact by default, in every language:**
    `format_interval`, `interval_cell` and an `IntervalEstimate` in
    `render_table` or `master_detail_table`. `22,430 (21,510–23,320)` is now
    written `22.4k (21.5–23.3k)`, or `22,4 Tsd. (21,5–23,3 Tsd.)` in German,
    where 0.1.241 wrote `22,400 (21,500–23,300)`. All three numbers take the
    unit of the largest, written on the estimate and on the interval. The
    digits rule of `format_interval` is unchanged.
    `format_interval(…; compact = false)`, `interval_cell(…; compact = false)`,
    `IntervalEstimate(…; compact = false)` and a column's
    `ColumnSpec(…; compact = false)` write the interval in full. **Breaking**
    for an app whose tests compare interval text from 10,000 up: update the
    expected text, or pass `compact = false`.
  - **A single number is compact on request**, since it may be an exact count:
    `format_number(x; compact = true)`, `number_cell(x; compact = true)`,
    `ColumnSpec(label; compact = true)`, `ColumnSummary(…; compact = true)` and
    `bound(x; compact = true)`. Without `digits` or `sigdigits` it keeps two
    significant digits and never cuts whole units (`76k`, `263k`, `1.7M`).
    With `digits` or `sigdigits` it keeps their digits, as an interval does
    (`sigdigits = 3`: `1.68M`). A group
    sum's range takes one unit, written once (`60–103 Tsd.`), and the browser
    writes a regrouped sum and a `bound` value the same as the server.
  - Downloads and sorting stay exact: the ⬇ CSV, `data-htmxo-number` and
    `data-sort-value` hold the unrounded number (a group sum: its rounded
    number written out, `29000`, as before).
  - The units and the threshold are `TableTexts` texts: `compact_thousand`,
    `compact_million`, `compact_billion`, `compact_trillion` (each with
    `{number}`) and `compact_from` (a whole number from 1,000 up), so
    `table_texts(:de; compact_from = 1000)` changes them.
  - `compact = true` with `percent = true` or with a `date` is refused.

  Todo `0d6os6z` (from UebernachtungsPrognose's decision `1urq7jz`), the
  user's answers on decision `028wwxo`, following the principle
  `german-compact-numbers`.

## 0.1.242

- `code_editor(...; language=:flatppl)` highlights FlatPPL models. `#` and
  `###` comments and `%` and `%%%` doc-comment prose read as comments, so
  words like `for` and `module` and a `$\theta_j$` in a model's prose stay
  prose; distributions and predefined sets read as types; `~`, `=`, `:=`,
  `->` and the model-building operations (`lawof`, `kernelof`, `iid`,
  `likelihoodof`, `bayesupdate`, …) as keywords; strings and numbers as
  such. The rules follow the canonical TextMate grammar of
  flatppl-grammars, and its word list (`keyword-lists.json`, MIT) is
  vendored unchanged into the bundle (`assets/code_editor/vendor/`), which
  grows by 6 KB. Before, a FlatPPL page had to pick `:julia`, which colours
  prose words as Julia keywords and leaves `%` notes as code, or `:text`,
  which colours nothing. `code_editor_assets()` documents its tuple for a
  hand-built head: splat it into `h.head(...)`. Snag
  `code-editor-no-f-25bba67f` (reporter SamplerPlayground:page).

## 0.1.241

- On a phone (a touch screen narrower than 576 px) a swiping row's cut edge
  shows a 44 px › or ‹ button over it, in the row's text colour: a gallery's
  tag chips, a card deck's (a glossary's) group pills and a `tabset` bar. A
  tap on it scrolls the row so the first item reaching into that edge comes
  whole to the other edge. The fade alone showed nothing where the cut fell
  in the gap between two items, and the row then looked complete: 4 of 105
  rows on Portfolio's phone pages, among them 40 hidden chips of 45 and four
  of six tabs. The button is for the finger only (hidden from a screen reader,
  out of the Tab order: every item stays reachable both ways), and a tap on it
  never lands on the half-shown item under it. The fade now ends 28 px short
  of the edge, where the chevron sits, and an item scrolled into view keeps
  68 px clear of a cut edge. The swipe-row runtime (`window.htmxoSwipeRow`)
  makes the buttons (`.htmxo-swipe-cue`, `data-htmxo-swipe-cue` = its side)
  beside the row in its parent, which it makes a containing block where it
  is not one (`data-htmxo-swipe-host`), and installs the rows' fade and
  buttons as its own style for every component, in place of each
  component's copy of the fade. A phone's desktop view, a tablet and a mouse
  keep the wrapping rows, with no button. Snag `swipe-row-cut-sh-0acbadf0`
  (reporter Portfolio), the user's pick on decision `0ifa6ah`.

## 0.1.240

- On a touch screen a column's ⓘ help mark keeps the size and place it has
  with a mouse, and a heading of any width breaks its lines where it does with
  a mouse; the 44 px target is a square centred on the glyph that takes no
  room in the heading (`htmxo_utility_styles`). Since 0.1.239 the
  mark was a 44 px inline box: every heading with one grew about 20 px, a
  marked column about 20 px wider, and a table with many marked columns could
  overflow its frame. A tap within 22 px of the glyph's centre still opens the
  help without sorting the column. The glyph now sits in a span of its own,
  `<span class="htmxo-column-help-glyph">`, inside the mark, so the target
  stays on the glyph when a narrow heading breaks after the mark's leading
  space. Snag `help-mark-44px-g-e892bc1c` (reporter Portfolio).

## 0.1.239

- On a touch screen (`pointer: coarse`: a phone, a tablet, a phone's desktop
  view) the small controls are at least 44 px tall, by padding, not larger
  text: a pinned term box's link to the glossary (`.htmxo-term-more`), a
  table's "Columns" button with its rows and Reset, a numbered document's
  contents links, and a column's ⓘ help mark, which becomes one 44 px box
  instead of a glyph whose box could split across two lines under a narrow
  heading (`htmxo_utility_styles`). So are a caption's buttons
  (`.caption-action`: a table's CSV button, and AlgebraOfVega's Export,
  Share and interval switches, which were 23 px) and the toggle of a long
  caption text (`caption_style`). A mouse keeps them as they were.
- On a phone (a touch screen narrower than 576 px) a `tabset` bar too wide for
  the screen stays one row that the finger swipes sideways, as a gallery's
  chips and a deck's pills do since 0.1.238, instead of wrapping onto rows
  that push the panel down (six tabs took four rows, 181 px, on a 390 px
  phone; `tabset_styles`). `tabset_script` now carries the same swipe-row
  runtime (`window.htmxoSwipeRow`) and hands it each tab bar: the open tab is
  scrolled into view, sideways only, when it opens, when a page is opened at
  it and when a tab bar in a panel shows, and the edge with more tabs beyond
  it fades (`data-htmxo-swipe-cut` on the row). A phone's desktop view, a
  tablet and a mouse keep the wrapping bar. Snag `used-htmxobjects-1608a157`
  (reporter Portfolio), user design pick `1d0jya5`.

## 0.1.238

- On a phone (a touch screen narrower than 576 px) a gallery's and a card
  deck's own bars leave the screen to the cards. `gallery_grid`'s toolbar
  keeps its place at the top but is slimmer (53 px instead of 83 px: a 44 px
  search box with less space around it), and a section's tag chips are one row
  the finger swipes sideways, each chip a 44 px target, instead of rows that
  pushed the first card down (45 chips took 13 rows, 367 px, on a 390 px
  phone). A `card_deck`'s bar, such as an opened glossary's, holds the search
  box and one swiping row of group pills, each 44 px tall (110 px instead of
  348 px for twelve topics). The pressed chip or chosen pill is scrolled into
  view, sideways only, when the row appears, when the page is opened with it
  and when it is tapped, and the edge with more chips or pills beyond it fades
  (`data-htmxo-swipe-cut` on the row). One runtime, `window.htmxoSwipeRow`,
  carried by `gallery_controls_script` and `card_deck_script`, serves both. A
  phone's desktop view, a tablet and a mouse keep the layout as it was, and a
  deck's long list of groups keeps its searchable list. Snag
  `gallery-and-deck-4a9edd54` (reporter Portfolio), the user's pick on
  Portfolio's decision `05kr94b`.

## 0.1.237

- `window.htmxoDeck.show(deck, id)` measures the deck's bar, so a script that
  has just opened a `<details>` around the deck can scroll to the card at once
  and land below the bar (`card_deck_script`). A page opened at a glossary
  entry (`#term-<id>`) now shows the entry below the glossary's sticky search
  bar on every load. On a fast load it could stop under the bar, because the
  scroll used the bar's height before the deck had measured it.

## 0.1.236

- A link to a collapsed glossary opens it, as a link to one of its entries
  (`#term-<id>`) does since 0.1.235, and so does a page opened at it. That is a
  link to the glossary's section, its bar or anything inside it, or to an
  element that begins with the glossary, such as an app's own
  `<section id="glossary">` around `glossary_section(g)` that a nav links to.
  It comes into view as any link's target does. A link to an element that only
  holds the glossary further down, such as a page's `<main>`, leaves it closed
  (`glossary_script`).

## 0.1.235

- `glossary_section` shows a glossary as a searchable deck of cards by
  default (`browse=true`): one card per entry, a search box that also finds an
  entry by its other spellings (`forms`), and the topics as pills with their
  number of entries, which follow the search while one is typed. Where the
  glossary sits among other content (no `level=1`) it starts collapsed behind
  one bar in the shared disclosure style, holding its heading and its size
  (`Glossary · 100 terms in 11 topics`); `collapsed=true/false` overrides. A
  link to an entry (`#term-<id>`), or a page opened at one, opens the glossary,
  clears a search or topic that hides the entry, scrolls to it and highlights
  it (`glossary_script`). `browse=false` keeps the definition list. Markdown,
  `?plain`, PDF reports and HXML are unchanged.
- `card_deck` takes `views=false` (no grid/carousel switch), `radio_max`
  (pills up to that many group choices; default 8), `group_counts=true`
  (each pill ends with its number of cards, following the search), and a
  card's `search` words, which its search finds it by without showing them.

## 0.1.234

- `serve` keeps request handlers off thread 1, which runs Julia's I/O loop.
  With two or more interactive threads, `parallel=false` (on HTTP.jl 2) and
  `parallel=:interactive` run each request on a task pinned to the least busy
  interactive thread other than thread 1, and a route operation that starts on
  `:interactive` is placed the same way. A request that blocks in a file call
  no longer holds back every other request's timers, subprocesses and
  file-system completions. A pinned task does not move to an idle thread later,
  and thread 1 handles no requests. Requests on `:default` (`parallel=true`, or
  no interactive threads) are placed as before. With one interactive thread
  requests still run on thread 1, and the `parallel=:interactive` warning now
  says so.

## 0.1.233

- A route docstring's `# Arguments` entries reach `reflect`, OpenAPI and
  generated form labels whole. An entry continued on further lines keeps
  them, joined with spaces (before, only its first line was read).
  ``- `a`, `b`: text`` documents each name, and the Julia manual's
  ``- `n::Integer=1`: text`` documents `n` (before, both read as
  undocumented). A paragraph indented under an entry after a blank line is
  its next paragraph: a generated control's help text, as in a `@param`
  docstring. A line of the section that is no entry, such as prose after the
  list, now stays in the OpenAPI operation `description` under its heading
  instead of being dropped.

## 0.1.232

- **Breaking:** query, urlencoded and multipart values bound to string vectors
  preserve empty items: `x=` now means `[""]`, including `@options` fields.
  To clear a vector, send `__htmxo_empty=x` with no `x` values in that source.
  Omission still uses the default. Generated controls, hidden fields, URLs,
  Records and saved page addresses use this marker automatically. Update old
  manual clear requests and saved links that used `x=`. JSON and numeric-vector
  blank conversion retain their existing behavior.

## 0.1.231

- `code_editor` keeps typed replacements exact when replacing a multiline
  selection at the end of the source. Its bundled CodeMirror view includes
  the upstream DOMReader fix, preventing an extra trailing newline in both
  `getValue` and the submitted form field. Intentional newlines are preserved.

## 0.1.230

- `export_site` and `adopt_export_site` resolve existing directory parents to
  physical paths on every platform, allowing ordinary macOS temporary paths
  and aliased workspace parents. Aliases share a destination lock; retargeted
  aliases and replaced parents are refused before promotion. Destination and
  snapshot symlinks, traversal out of a symlink with `..`, protected roots,
  and changed ownership inventories remain refused.

## 0.1.229

- `pdf_panel` loads PDF.js's image decoders, standard fonts and packed CMaps
  from standard distribution layouts automatically. `pdfjs_resources` selects
  an explicit resource root for other layouts, or disables that configuration
  with `nothing`. The document cache distinguishes resource configurations.

## 0.1.228

- `dispatch` accepts raw streaming response bodies without reading them first.
  Deferred reads retain the dispatch audience; public streams reject private
  opening markers across chunk boundaries. EOF, failed reads, rejection and
  explicit close release the source. HTTP 2 bodies retain the `CallbackBody`
  read/close interface; HTTP 1 IO bodies retain Julia's IO interface.

## 0.1.227

- `ExecutionResult.stdout_raw` and `stderr_raw` preserve bounded diagnostic
  bytes before UTF-8 display repair. Strict command consumers can validate the
  successful raw response together with stderr; existing display strings,
  constructors, byte limits and process outcomes retain their behavior.

## 0.1.226

- Add `code_editor` and `code_editor_assets`: a shared CodeMirror 6 source
  editor with pinned offline assets, named form values, Unicode-aware source
  diagnostics, read-only output, and a native textarea fallback. Editing,
  history, selection, highlighting and HTMX lifecycle belong to the component;
  applications retain their source rules and compile/share workflows.

## 0.1.225

- `export_site(; owner, replace=true)` stages and validates a new snapshot
  before replacing an unchanged snapshot labelled for the same application.
  `adopt_export_site(dir; owner)` explicitly registers an older snapshot without
  changing its content. Ownership inventories, exclusive destination locks,
  protected-path checks and recoverable promotion preserve the previous site
  on failure. Ordinary exports still refuse nonempty destinations.

## 0.1.224

- Preserve the concrete runtime catalog type across its latest-world build,
  reducing allocations when pages reuse cached runtime assets.
- `render_markdown(::Markdown.MD)` retains Julia's Markdown dialect and applies
  sortable-header and master/detail table policy in HTMXObjects. The string
  overload continues to use CommonMark. The test catalog adopts the adapter.
- Report Markdown and `pdf_report` preserve grouped table headers and merged
  cells with Pandoc grid tables. Ordinary Markdown (`?plain`, `?markdown` and
  `report=false`) keeps flattened pipe tables; simple tables stay unchanged.

## 0.1.223

- `command_executor(; concurrency=1)` returns an `Executor` that runs a
  `BoundedCommand(cmd, input; response_bytes, success_codes=(0,))` as a child
  process. A successful `execute` result holds at most `response_bytes` of
  raw standard output in `value`, with the child's exit code; standard error
  is bounded diagnostic text. The other outcomes are `:failed`, `:signaled`,
  `:output_limit` and `:timeout`. The executor reads both streams while the
  child runs, enforces the envelope's `wall_seconds`, stops the child at the
  deadline or when the calling task is interrupted (`SIGTERM`, then
  `SIGKILL`), and releases its slot on every outcome. It enforces no memory
  or task limit: an envelope that requests one is `:unavailable`.

## 0.1.222

- `TestRoutes` keeps its test catalog, metadata, current status and summary in
  Markdown responses (`?plain`, `?markdown` and `Accept: text/markdown`). The
  shared table omits selection and execution controls from Markdown while
  retaining them in HTML.

## 0.1.221

- Crowded tables first tighten default Pico cell spacing, then wrap overly
  wide text columns below their preferred width when needed to fit the
  container. Compact density, inline table widths, styled padding, controls and
  nonbreaking content retain their constraints; opening or filtering rows
  keeps the resulting column widths stable.

## 0.1.220

- `glossary_terms(content, glossary; audience)` returns the used entries with
  the same matching rules as automatic linking, including headings, code and
  control labels. It respects private content and nested card boundaries, so
  apps can render nearby definitions in HTML and standalone text exports.
- `Glossary(...; link_attrs=(data_kb_modal="",))` adds app attributes to term,
  tooltip-entry and related-entry links for integrations such as entry dialogs.
  Framework destinations and accessibility attributes remain protected.
- Document and test independent per-card glossaries: link the original content,
  then wrap it with `data_htmxo_no_terms=""` before embedding it in another page.

## 0.1.219

- An `__error__` hook can return `default_error()` to delegate an exception to
  the standard article, preserving its recorded id, caller-fault message,
  language and cause-display settings. Error capture and `__on_error__` run
  once. Returning `nothing` still produces empty content. A hook can thus
  return a retryable 503 for one exception and keep the standard rendering
  for all others.

## 0.1.218

- A response containing `master_detail_table(...; update_rows, update_groups)`
  can also replace a status element, even when the updates are nested inside
  that element. Updates travel in inert templates, keeping their table tags
  intact; the runtime applies all updates and lets htmx swap the remaining
  content. Rows-only responses retain their target and automatic-poller cleanup.

## 0.1.217

- `table_options(options; hidden_columns=["Draws"])` sets a generated
  single-choice table's opening columns in its `@options` declaration.
  It preserves option values, labels and record metadata, including when
  wrapping an existing `option_domain`. Hidden columns use the shared
  Columns menu, can be revealed or reset, and keep their defaults when
  the control refreshes. The radio/label column always stays visible.

## 0.1.216

- Tables name their rows: the cell that names a row is a row header,
  `<th scope="row">`, so a screen reader that moves down a column of numbers
  says the row's label with each value ("Clearance, 3.2"; WCAG 1.3.1).
  `master_detail_table` marks each master row's first cell (leaf rows, tree
  branches and group rows), and `render_table` (so `SemanticTable` too) its
  first column when that holds text, symbols, days or codes whose
  `ColumnSpec(labels)` name every value; a first column of numbers, Booleans
  or intervals is data and stays as it was. New keyword `row_header` on
  `sortable_table`, `render_table` and `master_detail_table`: `true` (the
  first column), a column's label or 1-based position, or `false` (none).
  `sortable_table`'s rows are built already, so it marks a column only when
  `row_header` names it, and keeps a cell written as `h.th(...; scope="row")`.
  A row of one cell (a table of one column, a heading spanning the table)
  has no header: there is no other cell for it to name.
  A row header looks and behaves as the cell it replaces (sort, search, CSV,
  the *Columns* menu, held widths, selection, hover linking, tree indentation),
  on a page without Pico too; Markdown and PDF are unchanged.
- In a `master_detail_table` the header cell also holds the row's controls,
  so it names its label alone (`aria-labelledby` the label, whose id is
  `rowlabel-<key>` beside the row's `row-<key>`): a screen reader says
  "Alpha", not "Details Alpha". The ▸/▾ glyphs the stylesheet draws on a
  label button are no longer part of that button's accessible name. While a
  table is grouped by its first column, which folds into the group headings,
  a leaf's first cell shown is its header instead.
- **Breaking** for a page whose own CSS or script selects the first cell of a
  `master_detail_table` row, or of a `render_table` row with a text first
  column, as `td` (`tr > td:first-child`, `row.querySelector('td')`): that
  cell is a `th` now. Select it without its tag (`tr > :first-child`,
  `row.cells[0]`), or pass `row_header=false` to keep every cell a `<td>`.

## 0.1.215

- A link to a table row or an `#id` followed on a page that is already open
  lands as a fresh navigation does: `url_anchor_script` follows every change of
  the address's `#` (a link on the page, a script setting `location.hash`, an
  address pasted in the same tab) and a link to the address the page already
  has. `#<key>` / `#row-<key>` opens the row's groups (a lazy group loads its
  rows) and its detail and scrolls the row in just below the sticky line and
  header; an `#id` inside a closed detail opens what holds it. Back and Forward
  keep the position the browser restores, as a reload does, and open what holds
  the target. Before, only the address the page was opened at was followed.

## 0.1.214

- A table claims a grid only where its rows have the arrow keys a grid
  promises. `sortable_table`, `render_table` and `master_detail_table` (flat,
  tree and grouped) write a plain `<table>`, which a screen reader reads with
  its own table commands, each cell announced with its column header. Before,
  every table was `role="grid"`, and tree and grouped tables
  `role="treegrid"`. A `selectable` table, whose rows move with ↑/↓, stays
  `role="grid"`, and a selectable tree or grouped table stays
  `role="treegrid"`. `sortable_table`'s `role` keyword now defaults to
  `:auto` (that choice); a string writes that role and `nothing` writes none.
- **Breaking** for a page that reads a tree row's ARIA: outside a treegrid,
  a tree or grouped table's row states its depth as `data-htmxo-level`, and
  no longer carries `aria-level` or `aria-expanded`, which ARIA allows on a
  row only in a treegrid. Its ▸/▾ buttons carry `aria-expanded`, and
  `data-htmxo-tree-open` / `data-htmxo-detail-open` keep the open state.
  Read those instead (CSS: `tr[data-htmxo-level="2"]`). Rows of a selectable
  tree still carry both.
- In a selectable tree or grouped `master_detail_table`, → opens a closed
  branch row or moves to its first child row, and ← closes an open one or
  moves to its parent row, as in an ARIA treegrid.

## 0.1.213

- A committed edit keeps the keyboard focus where the reader was. When a
  `semantic_app` form draws its controls again (a choice whose options read
  another input, a shared sidebar input another control reads, a checked
  `Records` list after any card edit), the field that had the focus takes it
  back, with its caret: the edited field after Enter, the next field after
  Tab, the newly chosen radio pill after an arrow key. Until now the focus
  fell back to the page, because htmx returns it after a swap only to an
  element with the same `id` and generated fields have none. The field is
  found again by its name and type (and value, for a radio or checkbox; the
  checked one when that value is no longer offered). A focus the reader moved
  elsewhere meanwhile stays. Automatic, through `semantic_refresh_script`;
  the generated markup is unchanged.

## 0.1.212

- A table keeps its search in the page address, as a `tabset` keeps its open
  tab: typing into a searchable `sortable_table`, `render_table` or
  `master_detail_table` writes the query as `?q.<id>=…` (`q` for a table
  without an `id`), clearing it removes it, and a page opened with it fills
  the field and filters on first paint, live and in a static export. A plain
  `?q=…` fills every table of the page that has no parameter of its own. New
  keyword `search_param`: a name of the table's own, or `nothing` to keep the
  table out of the address (it needs `searchable=true`). `htmxoTableSearch`
  does not write the address.
- A link reaches a `master_detail_table` row by its item's `key`: `#<key>` or
  `#row-<key>` opens the row in whatever grouping the table shows (a grouped
  leaf's id carries its group path, so no id named it), with its groups (a
  group whose rows load on demand loads them) and its detail, and a fresh
  navigation scrolls it in just below the sticky line and header
  (`url_anchor_script`). Opening a row's detail writes that link into the
  address (`#row-<key>` while another element has the id `<key>`), closing the
  row removes it, so the address bar is the row's link. A reload opens what
  the address names, the containing groups and details of an `#id` target
  included; it still keeps the browser's scroll position.

## 0.1.211

- `htmx_tabset` and `nav_sidebar` move their active mark without
  hyperscript. A click gives the clicked link `active_class` and the row's
  other links `inactive_class`, through one click handler on the tab row or on
  the sidebar's `<nav>`, which names the two classes as `data-active-class`
  and `data-inactive-class`. Until now each link did this in a hyperscript `_`
  attribute, so on a page built with `htmx(...; hyperscript_version=nothing)`
  a click loaded the link's content and left the mark on the old link, with no
  message. The links no longer carry a `_` attribute. A caller's own
  `onclick` in `htmx_tabset`'s `tab_attrs` still runs, and a Ctrl/Cmd- or
  Shift-click that opens the link elsewhere still leaves the mark.

## 0.1.210

- `IntervalEstimate`, `format_interval` and `interval_cell` read a `NaN` as no
  value, as they read `missing`, the way a computation that returns numbers
  only says "none". A `NaN` bound writes the estimate alone:
  `format_interval(5.0, NaN, NaN; texts = table_texts(:de))` is `5`, where it
  wrote `5 (NaN–NaN)`, the English word in a German table. A `NaN` estimate
  writes `–`, and its cell has no sort value and empty ⬇ CSV fields, as a
  missing value's has. A table of browser outputs and a `labels` column
  already write `NaN` as no value. An infinite bound is still a bound, an
  interval open at that end: `120 (80–∞)`. `format_number` and `number_cell`
  are unchanged.

## 0.1.209

- `pdf_report` sets a symbol in braces in a formula as an ordinary symbol, as
  TeX and the browser (KaTeX) do: `$0{,}61$`, the decimal comma, reads 0,61, and
  `$a{+}b$` has no space around `+` (`,` `;` `:` `+` `-` `=` `<` `>` `*`).
  Pandoc's Typst writer drops the braces, so the PDF printed `0, 61`. Braces that
  are a command's argument (`\text{,}`, `\frac{+}{-}`) are left as before.
- `pdf_report` reads the Markdown's blocks as the page does. A list, heading,
  block quote or rule written right under a line of text, which CommonMark (the
  page's parser) starts there and Pandoc's Markdown only after a blank line, was
  one running paragraph in the PDF (`**Liste:**` / `- a` / `- b` printed
  `Liste: - a - b`). The report now gets the blank line before each such block,
  found with the page's parser, so a wrapped `bis` / `2038. Danach` stays text,
  as on the page.

## 0.1.208

- A JSON request that sends one value for a keyword or `@param` declared as a
  `Vector` binds it as a one-element vector, as the same form field does:
  `{"tags":"x"}` binds `["x"]` and `{"values":3}` binds `[3.0]`. It used to
  answer 400 with JSON.jl's `applyeach not applicable …`. The value is decoded
  as strictly as an array element (`"3"` is still no `Float64`), JSON `""`
  binds `[""]` (a form's blank field still selects nothing), and `null` stays a
  400 unless the type is nullable, now with "a Vector takes a JSON array or one
  value, not null; send [] for none". `Union{Nothing,Vector{T}}` takes one value
  the same way.
- A JSON array for a keyword or `@param` declared with an abstract vector type
  such as `AbstractVector{String}` binds as a `Vector` of its element type. It
  answered 400, because JSON.jl builds only concrete arrays.
- A JSON array sent to an `@options`-backed vector `@param` selects each element
  from the domain. It was compared as a whole against each option, so every
  array answered 400 and a JSON client could not select two options. A single
  JSON `""` there is now the one-element selection `[""]` (a 400 unless `""` is
  an option) instead of an empty selection; send `[]` for none.

## 0.1.207

- `formparams(req)` reads a `multipart/form-data` body's text fields, in the
  value shape it returns for a urlencoded body: a `String`, or a
  `Vector{String}` for a repeated field. A file part is left out
  (`multipartparams`, or an `Upload` keyword, reads it). Until now it returned
  an empty dict for every multipart body, so a route body that read it, for
  example to refuse fields it does not take, saw none once its form gained a
  file input or a client sent `curl -F`. A multipart body that does not parse
  throws `HTMXObjects.UnreadableBody` (a 400), as `multipartparams` does.
- `formdata(req)` is `formparams` with a repeated field's last value, so it
  reads the same bodies. It used to parse any body as urlencoded, which threw
  `ArgumentError` on a `%` in a multipart or JSON body and otherwise invented
  keys from it. A JSON or other non-form body now gives an empty dict, and a bad
  `%` escape in a form stays literal, as in `formparams`.

## 0.1.206

- A result that a tabs page asks for the first time shows its operation's
  progress in the result while it computes, as the page's first load does:
  a tab the reader opens, a tab `open_tab` opens, and an input changed before
  the first answer arrived. Before, the first-time progress bar counted as a
  shown result, so the progress tree ran collapsed beside a bar that said
  nothing.
- A tab that `open_tab` opens for other inputs drops the result it showed and
  starts over as a tab opened for the first time, so the reader sees the new
  result's progress at once.
- `semantic_app(…; presentation=:tabs, progress_after=3)`: a refresh of a
  result on screen that is still running after that many seconds shows its
  progress in place of the old result. Quicker refreshes keep the old result
  as before; `progress_after=nothing` keeps it for the whole wait.

## 0.1.205

- A `tabset` opens its tabs without hyperscript. `tabset_script`, which every
  `htmx()` page carries, shows the clicked tab's panel, and a page without that
  script falls back to the call each tabset carries. So tabs work on a page
  that leaves hyperscript out (`htmx(...; hyperscript_version=nothing)`), on
  one without htmx, and in their static exports. Until now such a page wrote
  the tab's name to its address and kept showing the first panel, with no
  message. Tab links no longer carry a `_` attribute. A tab click is still
  not followed as a link and still does not reach click handlers around the
  tabset. `htmx_tabset` and `nav_sidebar` still move their highlight with
  hyperscript.

## 0.1.204

- Standalone `prewarm_routes!(…; operations=true)` follows a selected page
  on the running loopback server, warms its initial semantic view with the
  rendered form values, and records the built-in push stream for pending
  answers. Pass `browser=false` to keep the original request sequence.

## 0.1.203

- A mutation can return `open_tab("timecourse"; fit=name)` to select a newly
  added fit and open its result in place. The tab waits for the fit's control
  to refresh. The response can show a toast and the reader keeps other inputs.

## 0.1.202

- Tabbed semantic apps can set `sidebar_fold=(below=1100, label="Settings")`
  to give results the full width below a viewport breakpoint. A button above
  the tabs opens the shared inputs in place. Add `open=true` to start expanded.

## 0.1.201

- When a saved tabs-page link opens with a fallback choice, dependent controls
  and `Records` cards use that choice for their defaults, options, visibility
  and help text. Other edits in the link are preserved.

## 0.1.200

- When a link to a `semantic_app` tabs page names a removed or disabled
  single choice, the page explains which option its controls and results use.
  If there is no enabled default, the notice says the input has no selection.
  Static pages can also explain an unavailable choice when opened from a link.

## 0.1.199

- A shared input error leaves the `Records` editor open and preserves submitted
  card fields. `checked_records` raises the original error when an operation
  needs the checked values. Field conversion errors still reach operations
  that read the list directly. A form uses its recovered choice when drawing
  another control whose options or visibility depend on that choice.

## 0.1.198

- **Breaking:** With column-name groupings, `master_detail_table` now writes
  each interval in `?plain` Markdown as one rounded cell, as displayed on the
  page. Use the CSV download for the three exact numeric fields.

## 0.1.197

- A column name in `master_detail_table`'s `groupings` folds that column
  into its group headings while the level is active. CSV and plain Markdown
  keep one flat row per item, including exact interval estimates and bounds.

## 0.1.196

- Editable `Records` card names stay beside Include when they fit. Longer
  names move to the next line and wrap, whether the card is open or folded.

## 0.1.195

- `Records(...; check=:property)` checks each enabled card. Use
  `checked_records` for successful values and `record_faults` for omissions.
  The editor shows each message at its field and assigns plot colours to
  the successful cards in order.

## 0.1.194

- `max_sigdigits` lets `IntervalEstimate`, `format_interval` and `interval_cell`
  limit the displayed precision of narrow intervals. Wider intervals still use
  the precision their width supports. Sorting and CSV exports use the original values.

## 0.1.193

- Clicking a quoted reference in `pdf_panel` brings the first marked line
  below the sticky controls even when the document chooser wraps.

## 0.1.192

- `pdf_ref(...; page=5:6, quoted=...)` cites one quotation across consecutive
  PDF pages. Its link opens at the first page, and each part shares the
  citation's highlight colour and hover key.

## 0.1.191

- When a `Records` field reads another parameter and that value is invalid,
  the error message and form highlight identify the parameter that failed.
  An invalid value for the record field itself still identifies the card
  and field, for example `scenarios.1.vessel`.

## 0.1.190

- A crowded, normal-density Pico table halves its horizontal cell padding
  when whole `interval_cell` ranges would push it past its container.
  Columns share spare width to keep more ranges on one line. Wider tables
  return to their usual spacing.

## 0.1.189

- A result that computes in the browser (`@browser`) needs no view per value
  of a finite input (a `Bool`, an enum, `@options` pills) that its view reads
  only through `@browser` properties and shows with `bound(...)`: the browser
  computes it as it computes a continuous input. Until now every finite input
  the result was sent multiplied its views, so nine pills (24,300
  combinations) were refused at 64 even when every view differed only in its
  bound values. The page renders the view once at each other value of such an
  input; where it changes outside `bound` (the property's value read as it
  is), the input stays a view of its own. A finite input the view reads
  itself is one as before, and the refusal now names why each input needs
  views (snag `semantic-app-bro-1606f2b8`).

## 0.1.188

- `retained_roots(App)` returns the live source roots held for a routed app,
  keyed by retention key. Pass `retained_roots(provider, App)` to inspect a
  specific provider. Both forms preserve idle expiry and eviction order.

## 0.1.187

- Interval cells keep the lower and upper bounds together when the table has
  room. In narrower tables, an interval can wrap within its column.

## 0.1.186

- An operation can declare its executor, caller permissions, resource limits
  and example calls as ordinary graph properties. `execute` enforces admission
  and returns bounded diagnostics. `run_workload` checks an expected outcome
  through the same operation used by routes.

## 0.1.185

- `prewarm_workload!` now warms the browser navigation and attachment to
  load-triggered GET fragments of each selected page. Use `fragments=:selected`
  to restrict fragment starts to the addresses in the workload. Rendered
  `CallerFault` panels are valid fragment answers during warmup. The serving
  and precompilation request pools share a listener specialization. The
  package workload also restores native code for page and stream methods
  invalidated by application dependencies.

## 0.1.184

- Committing a valid input change on a generated tab starts its server refresh
  on the next browser turn, once dependent controls are ready. With Treebars
  0.1.5 or later, an ordinary result replaces the previous one directly from
  the operation stream, through the live target's usual swap handler.

## 0.1.183

- `send_ahead(() -> view(results))` builds an intermediate view only when
  its computation has a running poller. The builder runs at the call site,
  including in a queue worker. A stage reached before polling starts is skipped.

## 0.1.182

- On a generated tabbed page with shared inputs, the tab bar spans the
  sidebar and the result. Labels wrap when they exceed the app's full width.

## 0.1.181

- `htmx` and `pico_page` accept `html_attrs` for the opening `<html>` tag
  on live pages and HTML exports. Use `html_attrs=(; data_theme="light")`
  for a light-only Pico design.

## 0.1.180

- Use `theme=:nsiccha` in a live app or its HTML snapshot for the
  nsiccha.github.io portfolio's card grid, section headings and typography.

## 0.1.179

- `htmx` and `HTMXObjects.pico_page` accept a `theme` for live pages and
  HTML snapshots. Use `:juliabayes` for the bundled light and dark design
  with IBM Plex Sans, or supply your own CSS as text or a stylesheet link.

## 0.1.178

- `Records` accepts ordered `presets`, restored by Reset, and `label_from`
  for editable names derived from a field. Enabled cards show their series
  colours in the page's default categorical palette.

## 0.1.177

- `export_site` shares computed values across pages and releases cache entries
  held only by the export after its rendering tasks finish, including on error.
  Cleanup reaches the app and its queue worker. Custom report renderers can
  group their HTML and Markdown dispatches with `DynamicObjects.with_compute_scope`.

## 0.1.176

- `configure_job_queue!` accepts `worker_exeflags`, `worker_start` and
  `worker_preload`. Apps can set a worker-specific heap target and thread
  counts and load packages in the background before the first queued job.

## 0.1.175

- A fresh link to a `#id` in an eager `master_detail_table` detail opens the
  enclosing groups and details and scrolls the target into view, including in
  static exports.

## 0.1.174

- `relative_to = RelativeTo(columns; default, sigdigits, suffix, comparable)`
  on `sortable_table`, `render_table` and `master_detail_table` lets a reader
  show compared columns relative to one they pick. The toolbar gets a
  *Relative to* control (`texts.relative_to`, *Relativ zu* in German) before
  the *Columns* menu. Picking a label divides each compared number cell by the
  same row's cell of that label under the same `header_groups` heading, in the
  browser: times `2, 4, 8` read `0.5×, 1×, 2×` against `4`. The exact ratios
  are the sort keys and the ⬇ CSV numbers, and the CSV names a divided column
  `"Primal / A relative to B"` (`texts.relative_column`). Only the compared
  cells change, so open and loaded details, search, selection, hidden columns,
  regrouping, row updates, lazy group rows and hover linking keep their state.
  `comparable(item, column)` (an item of `master_detail_table`, a row of
  `render_table`; `data_htmxo_compare` on `sortable_table`'s cells) says which
  pairs may be divided: a pair with different keys, a `missing` key, no number
  or a reference of `0` reads `–` and sorts last in both directions. `default`
  opens the table relative to a label, written by the server, so `?plain`,
  Markdown and `pdf_report` show it too. The pick is kept per table `id` and
  page path; `htmxoTableRelative('#id'[, label])` reads or sets it and
  `htmxo:relative-changed` announces it (snag `build-a-master-d-31c79059`,
  design `1exoqn6`).
- `TableTexts` gains `relative_to`, `relative_absolute` and `relative_column`.

## 0.1.173

- A tree grouping (`groupings = [name => :children, …]`) keeps what the page
  changed in a leaf when the reader regroups. The other groupings and the
  flat view used to show copies of each leaf's tree row, and picking the tree
  again brought back the rows it held before: a leaf's status replaced by id
  while another grouping showed (an htmx out-of-band swap, a script) came back
  old, and the other grouping's copy took the update but was thrown away. Now
  the leaf's first row in the tree is the row every grouping shows, moved
  between them, and the leaf's other rows in the tree take its elements that
  have an id when the tree comes back, as an out-of-band swap updates every
  element of that id while the tree shows. A table that opens on another
  grouping puts the rows it shows into its tree the same way (snag
  `tree-regroup-liv-09cbe71c`).

## 0.1.172

- `serve` reports addresses that leave a proxy's mount prefix. A response a
  browser receives (a page navigation or an htmx request) under
  `X-Forwarded-Prefix`, such as the KB's `/p/<slug>`, is checked for an
  `href`, `src`, `action`, `formaction`, `hx-get`/`-post`/`-put`/`-patch`/`-delete`,
  `hx-push-url`, `hx-replace-url`, `ws-connect` or `sse-connect` holding a
  root-absolute path outside the prefix, which the browser sends to the
  proxy's root instead of the app. Each such address is logged once per
  process at `Warn` (`_group=:mount_url`), naming the request, the attribute
  and the address, up to 100 addresses. It finds the addresses the `@htmx`
  macro cannot see, such as a literal an app's helper function puts on an
  attribute. Script text (a hyperscript `_` attribute) and `Raw` markup are
  not read, the overlay bar's own address is not reported, and the page is
  sent unchanged (snag `relied-on-the-ht-e42acfbb`).
- The `@htmx` macro's hardcoded-URL warning now also covers `ws_connect`,
  `hx_push_url` and `hx_replace_url`, and no longer looks at `hx_target` (a
  CSS selector) or `hx_post_url` (no such attribute). Its attribute list and
  the response check's are one list.

## 0.1.171

- `serve(; dev=true)` is a development mode for iterating on an app's UI: a
  saved source edit is applied before the next request, without a restart,
  and every open page reloads itself at the same scroll position. Before each
  request it checks the source files of the packages under the dev roots (by
  default every package Revise tracks that is not installed from a registry;
  `dev_roots` names them instead): their size and modification time on every
  request, their content at most once a second. It applies a changed package
  with Revise's `revise(mod; force=false)`, which does not depend on a file
  watcher noticing the edit. Edits inside an `@htmx struct`'s property and
  route bodies apply as well. An edit Revise cannot apply in a running
  process, such as a new struct field, is listed at the bottom of every open
  page and in the log until the server restarts, and routes of that struct
  can fail until then; an error page reloads by itself too. It needs `using Revise` before the app is loaded, and is for
  development only, never a deployed app (decision 14xfxqy, todo 074575c).

## 0.1.170

- `serve(; compute_trace=:requested)` shows what one request computed: a
  request that carries `?__trace` or `X-HTMXO-Trace: 1` runs inside
  DynamicObjects' `with_compute_trace`, which counts per property the reads,
  memory hits, memoized computations, `@fresh` runs, disk loads, waits and
  errors with their times, and logs the invalidations that dropped values.
  `compute_trace=:all` traces every request; the default `false` traces
  nothing and ignores the flag and the header. The trace stays open until the
  request and every operation it started have ended, so a route that answers
  with a poller is traced to the end of its computation. A traced response
  carries `X-HTMXO-Trace-Id` and a `Server-Timing` header with the ten
  properties that took the most own time (browser developer tools show it), a
  full page traced on request adds the header to its own same-origin htmx
  requests, and a closed trace writes one log line (`_group=:trace`) naming
  its three slowest properties. The latest 100 closed traces (`trace_limit`
  on `RuntimeTracker` and `configure_runtime!`) are listed by `RuntimeRoutes`'
  new `traces` and `trace(id)` pages (Markdown with `?plain`) and returned by
  the new `request_traces` and `request_trace`, as `RequestTrace` records.
  Only the per-property table and the invalidation log are kept, never read
  arguments (todo 09gck4a, decision 1wbhyfs).

## 0.1.169

- A retained root keeps the construction keywords of its `@param`s and of its
  mounted children's: a page that mounts `@include steep = Part(; a=0.4)`, or
  is routed as `route!(App(; a=0.4))`, shows `a = 0.4` in every request, also
  when a managed `RootRetention` or the store `semantic_app` switches on
  serves it. Before, a request served from a retained root read the type
  default instead, from the first request under a managed `RootRetention`
  and from the second one under the semantic store (snag
  retained-semanti-865defc0). The fix is DynamicObjects' `remount`, which now
  keeps every keyword its retained object was constructed with, so the
  `[compat]` floor of DynamicObjects rises to 0.5.23.

## 0.1.168

- A Pico page's `.container` uses the window at every width, not only from a
  1280 px window: `pico_bridge()` (loaded by every `htmx(...; pico_version)`
  and `pico_page` shell) lets it fill the window up to 1600 px with a 2rem
  margin on each side from 576 px on, where Pico steps it at 510, 700 and
  950 px. A 980 px window, the width a phone's browser lays out in desktop
  view, now gets a 916 px column instead of 700 px; a 1100 px window 1036 px
  instead of 950 px. Below 576 px Pico already fills the window, padded, and
  that is unchanged. `--htmxo-container-max-width` and
  `--htmxo-container-gutter` tune it at every width as before.

## 0.1.167

- A word longer than a table column can be (an identifier, a URL, a long
  `code` span) no longer makes a `sortable_table`, `render_table` or
  `master_detail_table` wider than its room. When the columns would not fit,
  a column whose widest word is longer than 16rem, or 40% of the room if that
  is less, narrows until the table fits, never below that bound nor below text
  kept on one line, and the word breaks inside it; a `code` span shrinks with
  it. Other columns keep their widths, so a table that is wide for its number
  of columns still scrolls in its own box. Apps can drop `overflow-wrap:
  anywhere` rules added to cells for this (snag table-wider-than-be5313e7).
- A `SemanticStatus` keeps its glyph on the line of its label's first word:
  the HTML and HXML join them with a no-break space, so a narrow column no
  longer leaves "•" above "Unknown". Markdown and plain text are unchanged;
  search and the CSV read it as a space. A `white-space: nowrap` on a status
  cell added only to keep the glyph with its label can go.

## 0.1.166

- Readers choose a table's columns. A `sortable_table`, `render_table` or
  `master_detail_table` of four or more columns has a *Columns* menu
  (`Spalten` with `table_texts(:de)`) in its toolbar line: a checkbox per
  column, the first column always shown, a `header_groups` heading hiding or
  showing its columns together. `hidden_columns=["Kaltmiete", 7]` opens the
  table with columns hidden (labels, `"Group / Leaf"` or 1-based positions),
  `column_menu=false` leaves the menu out, `column_menu=true` adds it to a
  smaller table. The reader's choice is kept in the browser per table id and
  page path, by column name, with a *Reset* button. Hidden columns stay hidden
  through sorting, search, regrouping, lazy group rows, row updates and bound
  redraws; detail rows and spanning cells span the shown columns, and the
  column widths are held over them. The ⬇ CSV writes the shown columns,
  Markdown and PDF the columns the table opens with.
  `htmxoTableColumns(target[, columns])` reads or sets the shown columns, and
  `htmxo:columns-changed` announces a change. New table texts: `columns`,
  `columns_reset`.

## 0.1.165

- An app is mounted where `route!` put it, outside requests too.
  `route!(app; prefix="api")` now gives `app` and its `@include`d children
  the prefix request roots have: `app.__prefix__ == "/api"`, so `app / "x"`,
  `string(app)` and the result addresses of a `semantic_app` built from
  `app` or a child outside a request (a report, `to_markdown_string`,
  `pdf_report`) name the registered routes. Before, they named `/x`, no
  route answered, and each tab's Markdown result was silently empty.
- `route!` reads `prefix="/api"` and `"/api/"` as `"api"`; a leading slash
  used to produce `//api/…` addresses, which a browser reads as another host.
- A `semantic_app` tab whose result address no route answers raises an
  `ArgumentError` naming the address and the object's `__prefix__`, both
  when the page draws a browser-computed result and when its Markdown is
  written, instead of showing the tab empty. A route that fails still shows
  its error article, as before.

## 0.1.164

- A static export (`StaticExport`, `export_site`) no longer greys or removes
  a `semantic_app` control whose choices can change. Its refresh region,
  which only draws the control again through the server, loses that request
  and stays as it is under both `controls=:disable` and `controls=:remove`,
  so a browser-computed input keeps its full contrast and takes mouse input
  (the injected `[data-static-disabled]` style had dimmed it to 0.45 and set
  `pointer-events: none`). Operations that need the server are still greyed
  or removed.

## 0.1.163

- Tables accept independent `density=:compact` and `header_align=:left`
  options. Compact tables use readable 0.9rem text, tighter cells and less
  space around the CSV/caption area; header alignment leaves numeric cells
  right-aligned. Combine them with `class=""` for plain rows. The options
  work with `render_table`, `sortable_table`, `master_detail_table` and
  browser-computed rows. Existing defaults and detail-panel sizing stay the
  same; sorting, CSV download and sticky headers remain available.

## 0.1.162

- Generated number sliders in a `semantic_app` sidebar now fill a row above
  their exact number field and unit, keeping the full control width for
  dragging even when an inline row would fit. Other forms keep their existing
  wrapping layout. `--htmxo-sidebar-width` still includes padding and the
  divider; `calc(20rem + 1px)` leaves 304 px for controls at a 16 px root font.

## 0.1.161

- Table sorting keeps equal numeric cells and complete numeric
  `data-sort-value` keys in their incoming order in either direction,
  including signed zeros and equivalent decimal or exponent spellings.
  Server `default_sort`, browser header clicks and offline redraws agree;
  CSV retains the row order and original numeric values. Ordinary text keeps
  its natural text tie-break (`2 x 5` before `2 x 10`). At the same leading
  number, numeric keys precede text ascending and follow it descending.

## 0.1.160

- `semantic_app(...; presentation=:tabs, result_height)` accepts a named tuple
  or dictionary keyed by tab names. For example,
  `result_height=(figure=nothing, numbers="32rem")` keeps the Picture tab's
  charts and facts in the page flow while all the Table tab's tables share
  one 32rem scrolling box. Omitted tabs keep the `:window` default; explicit
  `nothing` removes a bound. Existing scalar values retain their behavior.

## 0.1.159

- A `<details>` among semantic content keeps its `<summary>` in plain text
  (`repr("text/plain", …)`): the summary is a paragraph of its own before the
  body, as a `SemanticDisclosure` writes its label, instead of being dropped as
  a toggle label. A `<details>` whose body writes nothing (only buttons, or
  nothing at all) writes nothing, its summary included, as a
  `SemanticDisclosure` with nothing to open does.
- Markdown reads (`to_markdown_string`, `?plain`, and the input to `pdf_report`)
  keep the first summary as a bold label before the body; a heading summary
  stays a heading. HTMX 1.4.1 supplies this Markdown rule and is now the
  minimum supported HTMX version. A later summary stays in the body in both
  text projections (snag `in-the-kb-lane-c-bacb9ce6`).
- The web and web app environments pin HTMX 1.4.1 with this rendering fix.

## 0.1.158

- `bound(x; labels)` and `ColumnSpec(label; labels)` accept `Inf` and `-Inf`
  as distinct keys. Beside `digits`, `sigdigits` or `percent`, labels name
  exceptions and other numbers use that format; labels alone remain exhaustive.
  `bound(x; unit = "years")` appends a no-break space and the unit only to a
  number, never a label or `–`. Thus a halving time can read `12.3 years` or
  `No finite halving time`, on the server, in Markdown/PDF and after offline
  browser recomputation. Label cells sort by their value and expose their
  text to search and CSV; other numbers retain their exact CSV value. A bound
  table sizes its label columns again when its results change into words.

## 0.1.157

- `pdf_report` keeps tall pictures and their full captions
  inside the page body, clear of the footer. Image widths are resolved before
  scaling, including wide intrinsic and percentage widths. A caption longer
  than a page keeps its measured wrapping width
  when the whole figure is scaled. Ordinary captions retain their text size.

## 0.1.156

- A `semantic_app(…; presentation=:tabs)` page's result taller than its bound
  scrolls inside itself instead of lengthening the page, so the inputs beside
  it and the text around it stay where they are. A 201-row table in a picture
  embedded in an article made the page 15,072 px tall; it now scrolls in a box
  no taller than the window. `semantic_app(…; result_height = "32rem")` bounds
  the results at that CSS length, and `result_height = nothing` keeps them
  growing with the page; the default is `:window`, the window's height less
  `--htmxo-sticky-top`. A result that fits its bound stays in the page as it
  is, so nothing in it (a glossary term's explanation, a focus ring) is cut at
  an edge. Inside the box a table's controls and header stick to the box top,
  and a wide table's own box fits inside it; sorting, search, CSV, the
  keyboard row moves, hover linking and the page's Markdown are unchanged
  (snag `keep-the-caesium-ac035f3b`).

## 0.1.155

- A generated `Bool` input is a switch where a change applies at once: the
  sidebar of a `semantic_app(…; presentation=:tabs)` page, the shared inputs
  `place=` puts in its tabs, and a following tab's own inputs, live and in a
  static export. In a form a button sends (an operation card, `operation_form`,
  a `:tabs` mutation) it stays a checkbox. A switch is the same
  `<input type="checkbox" value="true">` with `role="switch"`, which Pico draws
  as a switch, so submission, Reset, the page address, Copy link, `?plain`
  (☑/☐) and browser-computed results are unchanged, and a refresh of its
  controls draws it again. `@control(name) = :switch` or `:checkbox` beside the
  `@param name::Bool` chooses it for every generated form; on any other input
  the page refuses it with an `ArgumentError` naming the input. The `htmx()`
  shell draws a switch's "on" track in the text colour with a knob in the page
  colour, as a chosen pill is filled, never Pico's azure, also for a
  hand-placed `cinput(…; switch=true)` (snag `preserve-the-exi-b16bdeb1`).

## 0.1.154

- A result that computes in the browser (`@browser`) and reads a finite input
  whose default is computed from a fixed field (`settings::Any = (; family = 0)`,
  `@param family::Int = Int(settings.family)` with `@options(family)`) carries
  the view rendered for each value of that input. Until now every view held the
  result for the default, because an input that follows its computed default
  was left out of each view's address, so after the reader picked another value
  the page showed the default's text beside browser values for the new one, on
  a live page and in a static export alike. A view at another value now sends
  that value. A literal default was not affected.
- The static export's check (`export_site`, `dispatch(…; static)`) changes a
  continuous input whose default is computed from a fixed field too. It used to
  leave such an input out of the address it probed, so a result that showed it
  outside `bound(...)` exported without a word and went stale; now the export
  names it, as for an input with a literal default (snag
  `static-export-fi-2f405405`).

## 0.1.153

- A `semantic_app(…; presentation=:tabs)` page draws its controls again for
  an input whose `@options` range or computed default reads another input with
  a range declared after it. With `@param a::Float64 = 1.0` and
  `@options(a) = number_domain(0.0, 2b)` declared before `@param b::Float64`
  and `@options(b) = number_domain(0.0, 1.0)`, the request the page sends when
  `b` changes evaluated `2b` with the text it sent for `b` (`2 * "0.9"`):
  `MethodError: no method matching *(::Int64, ::String)`, and the page showed
  an error in place of the controls, the control of `a` with them. A computed
  default (`@param c::Float64 = 2b`) that an out-of-range `c` falls back to
  failed the same way. An input's range and default now read each input they
  name as its control shows it, whichever was declared first. Declared after
  `b`, or read through a property (`upper = 2b`), the range was already right
  (snag `options-param-re-3392079f`).

## 0.1.152

- `bound(x; labels = [0 => "No dose", 3 => "200 mg (level 3)", …])` writes a
  value as the text a table names for it, so a level or category a browser
  module computes reads as words: on the server, in the page's Markdown
  (which a PDF report reads), and in the browser after each computation.
  The table is a list of `value => text` pairs or a `Dict`; a key is a
  number (`3` also names a module's `3.0`), a `Bool` or text. A value the
  table does not name is an `ArgumentError` naming the value and the keys,
  thrown by the server and shown by the browser in the result as a module's
  error is, never a silent fallback; no value (`NaN`, `missing`, `nothing`)
  writes `–`. `labels` takes no `digits`, `sigdigits`, `percent` or `date`.
- `ColumnSpec(label; labels)` does the same for a table column, in any
  `render_table` and in a bound table the browser writes again: each cell
  shows its label and sorts by its value, and search and the ⬇ CSV read the
  label. `sortable_table` and `master_detail_table` refuse it, as they refuse
  the number and day keywords (snag `bound-cannot-sho-5a0dbf64`, user
  decision `07gq4zu`).

## 0.1.151

- `export_site` writes a page with a browser result (`@browser`) whose
  controls take their `@options` from a fixed field with a default, or from a
  property computed from fixed fields: `limits::Any = (; a = (0.0, 2.0))`
  with `@options(a) = number_domain(limits.a...)`, a view mounted with its
  ranges (`@include view = View(; limits)`), or a `Symbol` choice listing a
  fixed field's pairs. Until now each such control was refused with "the
  server draws the control of `a` again when other inputs change (its
  `@options` read `limits`)", though no control of the page can change
  `limits`. Options that read an input, directly or through a property
  (`lim = 2b`, `@options(a) = number_domain(0.0, lim)`), are still refused,
  and the refusal now names that input (`b`), not the property (snag
  `export-site-opti-97b7d7a9`).
- A live page draws a control again when an input its `@options` read
  through a property changes: with `lim = 2b` and `@options(a) =
  number_domain(0.0, lim)`, changing `b` now redraws the range of `a`. Until
  now only the names the declaration writes counted, so the slider of `a`
  kept the range of the first `b`.

## 0.1.150

- A page that shows several `semantic_app(…; presentation=:tabs)` apps keeps
  each app's inputs and open tab in the page address under the app's address
  name, its mount path with dots: two apps mounted at `/first` and `/second`
  that both have an input `rate` write `?first.rate=5&second.rate=9`, and the
  open tab of the first `first.tab=other`. Until now the address kept one
  `rate` and one `tab` for the whole page, the one changed last, and a
  reopened link set it in every app. A page that shows one app, the app's own
  page included, writes plain names as before (`?rate=5&tab=other`), and the
  root object's own app writes plain names beside the others. An app reads its
  own name first, else the plain one, so a link written with plain names opens
  as before; where an app without a name keeps an input plainly, an app with a
  name writes it under its own name even at its default, so it does not take
  the other app's value. The browser chooses the names (it sees the whole
  page: `semantic_follow_script`, `tabset_script`), the server reads the same
  names when it renders a page, and a static export (`export_site`) applies
  them when it loads. The forms and the tab bar carry the app's name as
  `data-htmxo-url-scope` (snag `put-two-mounted-398bd499`, user decision
  `1wq2uyi`).
- `tabset(…; url_scope="first")` names the app a tabset belongs to: on a page
  that shows apps of more than one name it keeps its tab as `?first.tab=`,
  else as `?tab=`. A custom `semantic_app` `layout(parts)` passes
  `url_scope=parts.url_scope`.

## 0.1.149

- A day computed in the browser shows as a date, and a `NaN` from a browser
  module as no value (snag `show-a-year-s-wi-b018d869`, design `1lzmd6s`).
  `bound(x; date = :long)` and `ColumnSpec(label; date = :short)` (also
  `:month`) write a number of milliseconds since 1970, UTC (the unit of
  JavaScript dates and of a plot's temporal axis), or a `Dates.Date`, as
  `format_date` writes that day in the language of `texts`: `16 November
  2019`, `16 Nov 2019`, `Nov 2019` (`16. Nov. 2019` in German), on the
  server's first paint and, through the new `htmxoDateText`, in the browser
  after each computation. A day cell sorts by its value and exports its ISO
  day (`2019-11-16`) to the ⬇ CSV; `ColumnSpec(…; date)` works in any
  `render_table` and also writes `Date` values, which a column without it
  still shows as ISO. A `NaN`, `±Inf`, `missing` or `nothing` is no day:
  `–`. `date` takes no `digits`, `sigdigits` or `percent`, and
  `sortable_table` / `master_detail_table` refuse it as they refuse those.
- `bound(x)` and a table of browser outputs (`render_table(bound(p; columns))`)
  write a `NaN` as no value, `–`, as they write `missing`: in the table an
  empty number cell with no sort value and an empty ⬇ CSV field, on the server
  and in the browser. A module that returns numbers only has no other way to
  say "no reading". **Behaviour change** for those two only: they used to
  write `NaN`. `format_number(NaN)` and other tables still write `NaN`.
- The month names and layout of a day's style reach the browser only where a
  day is written (a bound mark's `data-htmxo-format`, a bound table's column
  description), so a page or table without days is byte-identical apart from
  the shared runtime's new `htmxoDateText`, which carries no month names.

## 0.1.148

- A `semantic_app(…; presentation=:tabs)` page with a sidebar is as tall as
  its inputs and results. Its layout took the window's height as its least
  height, which suits `app_layout` as a page's shell but not a part of a page:
  shown between two paragraphs of an article, the surface stayed one window
  tall and left the window's height less its content empty before the next
  paragraph (462 px in a 700 px window, 962 px in a 1200 px one), and a page
  holding only the surface scrolled although its content fitted (snag
  `tabs-surface-wit-b2cf6818`). An `app_layout` that is the page's shell still
  fills the window, its sidebar's divider reaching the window's bottom.

## 0.1.147

- A number input with a range (`number_domain`, `ninput(…; domain)`) stays
  inside a column narrower than its row. The slider (at least 5rem), the 7rem
  field and the unit kept one row that never wrapped, about 230 px wide, so in
  the 12rem sidebar of a `semantic_app(…; presentation=:tabs, shared=…)` page
  (176 px inside its padding) the unit was drawn up to 41 px into the result
  column, over the result's own text, and even a field without a unit crossed
  the divider (snag `number-control-u-68445236`). The row now wraps: in such a
  column the slider takes a line of its own, as wide as the column, above the
  field and its unit; a unit too long to fit beside its field goes under it.
  A column wide enough keeps the one row as before. The field and its unit
  are one `span.htmxo-number-entry` inside `.htmxo-number`, the slider after
  it; the field still comes first, so the label names it. An app stylesheet
  that selected `.htmxo-number > input[type="number"]` or
  `.htmxo-number > .htmxo-number-unit` selects them under
  `.htmxo-number-entry` now.

## 0.1.146

- The "Shown at" statement before each result of a
  `semantic_app(…; presentation=:tabs)` page's Markdown and PDF (`?plain`, a
  report, `pdf_report`) puts a colon after each input's label and each input
  on a line of its own: "Shown at:", then "Slope (per day): 0.20" and
  "Intercept: 80 units" below it, as one paragraph of lines. Since 0.1.135 it
  was one line, "Shown at: Slope (per day) 0.20; Intercept 80 units", in which
  a label that is a phrase with a comma ran into its value. A German page
  writes "Dargestellt bei:" and "Bezeichnung: Wert"; a label that ends in a
  colon keeps its own; a list of records writes its fields the same way,
  "Scenario (Dose (mg): 5)". The HTML page is unchanged (snag
  `shown-at-line-ru-25ece17f`, user decision `0xxd4et`).

## 0.1.145

- A numbered report's PDF contents list lists the sections `contents()`
  lists, and no other heading. Typst's outline used to list every heading of
  the PDF: an article's header and a plain `h.h2` in a view, once per state a
  `semantic_app` report shows, so BRR's snow report listed 12 entries where
  its page lists 2 (snag `pdf-contents-lis-087ca53a`). A report's Markdown
  (`to_markdown_string(…; report=true)`, `pdf_report(value, …)`) now marks the
  heading of each listed section with the class `htmxo-contents-entry`
  (`## 1 Results {#section-1 .htmxo-contents-entry}`), and `pdf_report`
  points the outline at those headings alone. Listed: each numbered section,
  and a `SemanticSection` written outside any numbered document, such as a
  closing "About this document" a report appends to its numbered body. Not
  listed: the document's title (`level=1`), a section inside the numbered
  document that took no number, and every heading that is not a
  `SemanticSection`'s. Those stay headings of the body and bookmarks of the
  PDF. Ordinary Markdown (`?plain`) is unchanged, and report Markdown that
  marks no heading keeps the outline of every heading.

## 0.1.144

- A static export no longer refuses a browser result (`@browser`) for markup
  that differs between two renders of the same inputs. Under a root with
  `__glossary__`, a result whose text used a term was refused with one "shows
  `a` outside `bound`" line per continuous input, although every input was
  shown through `bound(...)`: a linked term's definition carries an id that is
  new in every answer, and the export took that difference for the input's
  (snag `browser-result-u-88fa1fae`). When a view rendered with an input
  changed differs, the export now renders the unchanged inputs once more and
  names the input only if the view differs in more than those two renders do.
  A view that writes an id or a time of its own exports the same way. A
  refusal quotes what changed (`… for slope 2.0` becomes `… for slope 2.2…`),
  and a result whose renders of the same inputs do not line up, because it
  holds more or less markup each time, is named once, saying so.

## 0.1.143

- `pdf_report` keeps a captioned figure's pictures and caption on one page
  with or without an id. Quarto makes a figure only of a div whose id starts
  with `fig-` (a table with `tbl-`), so an id-less `with_caption` figure, such
  as AoV's `with_plot_caption` without `id=`, was a picture and a separate
  paragraph: the picture could end one page and its caption start the next,
  untagged as a caption (snag `pdf-report-id-le-8a1607df`). A report's
  Markdown (`report=true`, and every `pdf_report(value, …)`) now writes a
  `<!-- htmxo:caption -->` line just before the caption of each captioned
  figure Quarto does not float, and `pdf_report` sets a figure of pictures
  marked so as one Typst figure, its caption tagged `Caption`, that moves to
  the next page whole. An id-less captioned `render_table` becomes a captioned
  table the same way: its caption above it and tagged, the table still
  breaking across pages (HTMXObjects todo `0ikz55q`). A figure taller than
  the page's text area, with an id or without, has its pictures scaled down
  until it fits with its caption, where its caption ran over the page bottom.
  Figures of other content (prose, code) are unchanged, and so is Markdown
  outside a report. Regenerate saved report Markdown to get the marks. A
  figure Quarto numbers (`fig-…`) prints as before unless it is taller than a
  page.

## 0.1.142

- A computed default that reads no input stays static on an input that has a
  `@relevant` condition or declared `@options`. With
  `settings::Any = (; start = 1.0)`, `@param limit::Float64 = Float64(settings.start)`
  and `@relevant(limit) = has_limit`, the inputs the condition reads were
  taken as inputs the default reads, because both are arguments of the one
  call that extracts `limit`. The struct's first `@options` declaration was
  taken the same way for every input with a declared domain. Such an input now
  behaves as it already did without them: `export_site` writes a page with a
  browser result (`@browser`) instead of refusing it with "the server draws
  the control of `limit` again when other inputs change (its default reads
  other inputs)", a live page no longer asks the server to draw the controls
  again when `has_limit` changes, and the page address default of `limit` is
  its value, not `null`. A default that does read an input (`= median / 2`,
  `= has_limit ? 1.0 : 2.0`) is unchanged.
- That refusal names the inputs the default reads: "(its default reads
  `median`)" (snag `export-site-rele-5a6fd953`).

## 0.1.141

- A private `pdf_report` keeps the "not public" label ("nicht öffentlich")
  of a block of private content on the page where that content starts. The
  label is the first paragraph of the block's `::: {.htmxo-private}` div,
  `*not public*`, and nothing held it to the next block, so a private section
  starting near a page end left the label alone at the bottom of one page and
  the section's heading at the top of the next (snag
  `pdf-report-priva-c25e0698`). `pdf-report-labels.lua` now makes that
  paragraph sticky, as it does a disclosure's `::: {.htmxo-label}`; the
  private content itself can still continue across pages, paragraph spacing
  is unchanged, and the Markdown is the same as before.

## 0.1.140

- In a `numbered(…)` document, the captioned figures and tables of a
  `semantic_app(…; presentation=:tabs)` result computed in the browser
  (`@browser`) take the document's next numbers ("Figure 1:", "Table 1:"), in
  reading order, on the page and in its Markdown and PDF alike, and `ref(id)`
  cites them. Since 0.1.135 they took none. The views the browser switches
  between for a finite input read the same numbers as the view shown. The
  page fetches each view with its captions' numbers left as markers, which the
  document fills in when it renders; the Markdown asks the result with the
  counts the document had reached at the view, and the result numbers its own
  captions from there in the page's reading order. A report's further states
  (`report_states`) are only in the report and take no number, so every number
  in the report reads as on the page; a state's copy renames its element ids
  (`fig-curve` becomes `fig-curve-state-1`), since a PDF refuses a cited id it
  finds twice, so `ref` cites the copy at the page's inputs. A result the
  server computes, which the page loads later, still takes none, as
  `numbered` documents for lazily loaded content; sections inside a result
  take none either. Outside a `numbered` document nothing changes (snag
  `semantic-app-tab-c64170a6`, user decision `1gxfoo7`).

## 0.1.139

- `pdf_report` sizes a table's columns by their content, as a browser sizes an
  HTML table: each column is at least as wide as its longest word, and the
  room left goes to the columns whose text would otherwise wrap, in proportion
  to how much longer their text is than their longest word. Pandoc gave a
  table with a row longer than 72 characters equal columns (from HTMX's equal
  `---` separators), so a long label wrapped to 8–10 lines beside nearly empty
  number columns, and a one-word header such as `Attempted` was hyphenated. A
  table that fits keeps its natural widths, and unequal widths an author wrote
  in hand-made Markdown are kept. A row that fits on a page is no longer split
  between two pages; a row taller than a page still breaks, so none of it runs
  past the page bottom. The table, its header and data cells, its caption and
  both PDF standards are unchanged. Done by `pdf-report-tables.lua`, which hands
  each table to `pdf-report-table` in `pdf-report-tables.typ` (snag
  `export-the-caesi-d781d110`, which also covers todo `0cjfnl2`). A
  600-row × 7-column table compiles in about 4.2 s and 990 MB instead of
  2.3 s and 610 MB (and on 47 pages instead of 124).

## 0.1.138

- A `@browser` module's data argument may be a matrix. The page passes a
  `Matrix` (any `AbstractMatrix`) property as the array of its rows, `m[i][j]`
  holding Julia's `m[i+1, j+1]`, which is the shape `ReactiveKernels.js_source`
  modules take (RK 0.1.264, RK decision `1r7ufgm`); one without rows arrives
  as an empty array whose `cols` is its column count
  (`Object.assign([], { cols: 3 })` for `zeros(0, 3)`), and `[]` is 0×0.
  Entries travel as vector entries do: `Inf`, `NaN` and `-0.0` intact, `Bool`s
  as booleans. Such a page answered HTTP 500 before, an `ArgumentError` that
  the argument is a `Matrix{Float64}` (snag `browser-module-m-1d4c9b53`).
  Arrays of three or more dimensions stay refused.

## 0.1.137

- A number field drawn from a `number_domain` with a `step` takes any number
  in the interval, as the server does: the step is the grid of the slider and
  of the field's arrow keys, no longer the field's own `step` attribute.
  Before, a number typed between grid values (273 on `50 .. 400` with
  `step=10`, 12.34 on `5 .. 20` with `step=0.5`) was invalid in the browser
  (`stepMismatch`), so native submission refused it and a result that
  follows its inputs, `@browser` ones included, silently kept the last
  valid values. The field's `step` is now `any`, or `1` for a whole-number
  input; `number_control_script` keeps the arrow keys on the grid (273 steps
  up to 280 and down to 270) and announces each step as `input` then
  `change`, as the browser does. The slider, `number_record` and
  `data-htmxo-number` are unchanged (snag `use-number-domai-f74b4f09`).

## 0.1.136

- A `semantic_app(…; presentation=:tabs)` page's Markdown (`?plain`,
  `Accept: text/markdown`, `to_markdown_string`, and a report:
  `dispatch(…; report=true)`, `pdf_report`) writes each tab's **result**: its
  label, then what the result's own address answers as Markdown at the page's
  inputs (the report view in a report), as `/result` read alone answers it.
  A result computed in the browser (`@browser`) is drawn by the server, so a
  PDF gets its figures as pictures and its facts and tables as text, without
  its buttons. Before, such a tab wrote the view's HTML as one line of raw
  HTML, which a PDF drops, and a result the server computes wrote nothing
  but its label (snag semantic-app-tab-91e9c1d6). A result takes no number in
  a `numbered` document, as on the page. The HTML page is unchanged and asks
  no result it does not show; a Markdown read asks each tab's result once.
- Each tab's result there starts with a line naming the inputs it reads and
  their values as their controls show them: "Shown at: Slope (per day) 0.20;
  Intercept 80 units" (a number range's `digits` and `unit`, an option's
  label, yes/no for a checkbox, each switched-on record of a `Records` list).
  New `ErrorTexts` texts `shown_at` ("Shown at", German "Dargestellt bei"),
  `shown_yes` and `shown_no` ("yes"/"no", "ja"/"nein").
- `semantic_app(…; presentation=:tabs, report_states=["Steep" => (a = 0.5,),
  (b = 20.0,)])`: in a report only, each tab is written again for each
  declared state that names an input it reads, with that state's values in
  place of the page's, its own "Shown at" line and, before it, its caption
  when it has one. A state names inputs of the page (else an
  `ArgumentError`), and a value an input refuses makes the report throw.
  The page and an ordinary Markdown read are unchanged.

## 0.1.135

- A `SemanticProse`'s own headings follow the nesting, as a
  `SemanticSection`'s do, in its Markdown (`?plain`, `to_markdown_string`,
  `pdf_report`) and HTML (pages, static export) projections. Its shallowest
  heading is at the level a section opens where the prose renders (`##` /
  `<h2>` at the top of a page, one below each enclosing section or card
  heading), each other heading at most one level below the heading before it
  (a skipped level is closed up), none deeper than the sixth. A Julia
  docstring's `# Usage` inside a section headed `####` is now `#####`, so a
  `pdf_report` of it passes PDF/UA-1 where it failed with "the first heading
  must be of level 1" / "skipped from heading level 1 to 3" (snag
  `semanticprose-em-202acc7a`, design decision `120mafs`). Only heading lines
  change in the Markdown (a setext heading becomes one `#` line); prose
  without headings, or whose headings already sit there, is unchanged, and
  plain text keeps the source. Glossary-linked prose is placed the same way.
  A top-level prose's `# Title` is now `##` / `<h2>`; a page's title is
  `SemanticSection(title; level=1)`. Hand demotion of embedded headings
  (TenderViews' `_nest_headings`) is no longer needed and does no harm.

## 0.1.134

- `number_domain(…; digits=k)` sets how many decimals the generated number
  field **shows** while the reader is not editing it, written as
  `format_number(x; digits=k)` writes it: with `digits=4` a fitted default of
  0.003035586062774531 shows as `0.0030` (0.004 as `0.0040`) instead of the
  full value clipped by the field. Only the text is rounded: the field keeps
  the exact value, so the form submits it, `@browser` results read it, the
  page address leaves out a value equal to its default, Reset writes the
  default back, and clicking or tabbing into the field shows the value in
  full for typing. The rounded text is drawn over the field (`<span
  class="htmxo-number-value">` around the field holds a
  `.htmxo-number-shown` text, hidden from assistive technology) and
  `number_control_script` keeps it on the field's value; a page without the
  script shows the field's own text. `digits` is 0 to 10.
- **Behaviour change:** a value picked on the slider of a domain without
  `step` keeps three significant digits whether or not `digits` is given, as
  the explainer pictures pick them. Before, `digits` rounded slider values to
  that many decimals (0.0039 for `digits=4` where three significant digits give
  0.00387), which made a `log` slider jump in 10 % steps at its low end, and
  `digits` did not change what the field showed.

## 0.1.133

- Requires HTMX.jl 1.3 (`[compat] HTMX = "1.3"`). A report's Markdown
  (`pdf_report(value, …)`, `to_markdown_string(x; report=true)`,
  `dispatch(…; report=true)`) writes a plain `h.section` or `h.article`
  without the `---` line HTMX.jl puts before it for a Markdown reader, through
  HTMX.jl's `HTMX.with_markdown_seams`. Pandoc read that line as a horizontal
  rule, so the PDF drew a centred line before every such element where the
  page has none: under the title of `pdf_report(h.article(h.h1(…), …))`, and
  before each section of a report built from plain sections. A linked
  section's id stays on its heading (`## Eins {#t}`), an `h.hr()` keeps its
  rule, and ordinary Markdown (`?plain`, `Accept: text/markdown`, and
  `report=false` inside a report) keeps the `---`.

## 0.1.132

- **Breaking:** `bound(x)` writes a number as `format_number` writes it,
  on the server and after each browser computation alike: `2.0` writes `2`,
  `3.81e-5` writes `3.81·10⁻⁵` and an integer takes the thousands separator
  (`1,234`). `bound(x; digits=k)` writes exactly `k` decimals, halves away
  from zero (`0.120` for `digits=3`, `45` for `digits=0`), where it wrote
  Julia's `string(round(x; digits=k))` (`0.12`, `45.0`). A page that showed
  `bound(x; digits)` text changes to that; the value in the graph is never
  rounded.
- `bound(x; sigdigits, percent, texts)`: significant digits, a share as a
  percent (`percent=true` writes 0.45 as `45%`, `45 %` with
  `texts=table_texts(:de)`) and the table language's marks (`0,120`).
- `render_table(bound(p; columns))` on a `semantic_app` page that computes
  `p` in the browser is written again after each computation, offline and in
  a static `export_site` page: each cell as the server writes it (its sort
  value and ⬇ CSV value the unrounded number), with the reader's sort, the
  search, the row count and the hover-link keys following. Such a table
  refuses `cell`, `search_text`, `selectable`, a function `link_key` and sort
  keys computed by functions, which the browser cannot run.
- `ColumnSpec(label; digits, sigdigits, percent)` says how `render_table`
  writes the column's numbers (`"share" => ColumnSpec("Share"; digits=3)`);
  integers are number cells in such a column. `sortable_table` and
  `master_detail_table`, whose cells are built already, refuse it.
- `render_table(…; link_key=:column)` keys each row by its value in that
  column, a number as the browser's `String(x)` writes it (`20` for 20.0), as
  AlgebraOfVega keys a plot's marks by the same column.
- `format_number` and `number_cell` take `percent=true`; `TableTexts` has a
  `percent` text (`{number}%`, German `{number} %` with a no-break space).
  The percent is 100x with the decimal point moved, so 0.145 is 14.5 and
  rounds to `15%`.

## 0.1.131

- Requires HTMX.jl 1.2.1 (`[compat] HTMX = "1.2.1"`). Private block content
  written as Markdown is laid out by HTMX.jl's public `HTMX.markdown_div` and
  `HTMX.markdown_block_context` instead of HTMX.jl's internal Markdown stream.
  Where a block can start (top level, a `div`, `article`, `section`, `figure`,
  `blockquote`, `header`, after a list, nested marks) its
  `::: {.htmxo-private}` block is unchanged.
- Elsewhere it is one span that holds its content on its line, its parts set
  off by a line break: `## [*not public:* …]{.htmxo-private}` in a heading,
  `- [*not public:* \` then `…]{.htmxo-private}` in a list item, the same
  inside a link, and `[*not public:* <br>…]{.htmxo-private}` in a table cell.
  Before, a heading, list item or link held a fence that broke it.

## 0.1.130

- `bound(x; columns=…)` of single-value outputs (a number, a `Bool`, text) is
  a table of one row: `bound(prediction; columns=(:half,))` with
  `half::Float64` gives `Tables.getcolumn(b, :half) == [half]`, so a plot can
  draw a mark at a value the browser computes (a rule at `prediction.half`)
  and the page keeps it following the inputs offline. In the browser each
  such column becomes a one-value array (`n = 1`) for `AoV.updateData` and the
  `htmxo:bound-columns` event; before, the server refused the output as not a
  vector and the browser would have emptied the table. A table still does not
  mix single values and vectors: the error names both kinds and the table the
  single values can have. An output that is neither (a matrix) is refused
  naming its type.

## 0.1.129

- `numbered(content...)` numbers the sections, captioned figures and captioned
  tables inside it, with the same numbers in the HTML page, its Markdown and a
  `pdf_report` made from it: a `SemanticSection`'s title starts with `1`, `2.1`,
  …, a caption from `with_caption` or AlgebraOfVega's `with_plot_caption` with
  "Figure 3:", and a captioned table's with "Table 1:" (a caption without a
  title shows its number in bold by itself). `contents()` inside it
  shows its numbered sections as a box of links on the page and becomes Typst's
  contents list, with page numbers, in the PDF; `ref(id)` cites a numbered
  element as a link reading "Figure 3" or "Section 2.1". The words follow the
  page's language, or `texts=numbering_texts(:de)`. Pages that do not use
  `numbered` render as before.
- `render_caption` and `with_caption` take `kind=:figure` / `:table` (or
  `nothing` for no number) and `render_caption` an `id`, the figure `ref` cites.
- `pdf_report` switches Typst's own figure and table numbers off for a numbered
  document, so nothing is numbered twice, and refuses `number_sections=true`
  for it and `toc=true` beside a `contents()`.
- A `SemanticAlternatives` view after the first is wrapped in `html_only` in its
  HTML, which it already was in effect: Markdown writes the first view alone.
- `html_only(content)` renders its content in HTML as an element's child does:
  plain text, a vector or `nothing` inside it no longer throws a `MethodError`,
  and text is escaped. Content that rendered before renders the same bytes.

## 0.1.128

- A `semantic_app` result computed in the browser (`@browser`) follows an
  input while it moves: each `input` event of an input it reads (a
  `number_domain` slider held down, a number being typed) recomputes it, at
  most once an animation frame and never while its previous computation still
  runs, with the newest values. Before, it waited for the `change` on release,
  like a result asked of the server. A result asked of the server and the page
  address still follow the `change` (`semantic_follow_script`).

## 0.1.127

- A `semantic_app(…; presentation=:tabs)` page has a Reset button that returns
  every input to what the page shows when its address names nothing: the
  sidebar's and each tab's, to its `values=` entry or declared default; a
  computed default or `@resets` target follows its default again, and a list
  of records goes back to its one default record. The browser does it, so a
  static `export_site` page resets offline, with no request. Results, bound
  values, number sliders, choice lists and the page address follow as after a
  change the reader made. The open tab stays.
- The Reset ends the sidebar, or, on a page without one, follows each tab's
  inputs. A custom `layout(parts)` places `parts.reset` and a custom
  `render_operation(entry)` `entry.reset` (`nothing` where the default draws
  none). `semantic_app(…; reset=false)` draws none; on a page with
  `url_state=false` its forms carry `data-htmxo-defaults` for it. Its words are
  `ErrorTexts`' new `reset_inputs` (`Reset`, German `Zurücksetzen`).

## 0.1.126

- A caption without a title shows its summary alone: `CaptionSpec(; title="",
  short=text)` renders `text`, in HTML and Markdown, through `render_caption`,
  `with_caption`, the tables' `caption=` and AoV's `with_plot_caption`. Before,
  it rendered an empty `<strong></strong>` (`****` in Markdown) and a leading
  ` — `. A blank tier (whitespace only) is left out with its ` — ` in general:
  a blank summary leaves the title alone, and a long text with neither title
  nor summary opens the Markdown caption without a dash. Captions with a
  title are unchanged (snag `caption-empty-ti-4b05b833`).

## 0.1.125

- The table `bound(x; columns)` makes is its own `Tables.columns`, so it
  stays bound inside a plot's data: AlgebraOfGraphics' `data(b)` keeps
  `Tables.columns(b)`, which is now `b` itself and no longer a plain named
  tuple of its columns, so a plotting package reading a layer's data back can
  call `bound_columns_attrs` on it for the element that draws it. Its columns
  are only the chosen outputs: asking it for another output is an
  `ArgumentError` naming the columns it has.
- `bound(x; columns)` naming an output `x` lacks, an output that is not a
  vector, or outputs of different lengths raises the `ArgumentError` naming
  `x` that it was written to raise, where it raised
  `type Symbol has no field value`.

## 0.1.124

- `format_date(d; texts = table_texts(), style = :long)` writes a `Date` in
  the language of a table's texts, the date counterpart of `format_number`:
  `:long` writes `1 October 2015` / `1. Oktober 2015`, `:short` writes
  `1 Oct 2015` / `1. Okt. 2015` and `:month` writes `Oct 2015` / `Okt. 2015`.
  `missing` and `nothing` write `–`; a `DateTime` is refused (pass `Date(x)`).
- `TableTexts` carries the words: `months` and `months_short` (twelve names
  each, January first, the CLDR names browsers write) and the layouts
  `date_long`, `date_short` and `date_month`, which take `{day}`, `{month}`,
  `{month_short}` and `{year}`. `table_texts(; date_long = "{month} {day},
  {year}")` writes American English. A table's HTML is unchanged: the date
  texts are not among the texts a table sends the browser.

## 0.1.123

- `render_table` writes no value, `missing` or `nothing`, as `–` with no sort
  value and an empty ⬇ CSV field (an empty `number_cell`), in every column.
  Before, it wrote the words `missing` and `nothing`, which also sorted as
  text among the numbers. In a column of numbers or `IntervalEstimate`s the
  dash sits at the right with them, and an interval column keeps its five
  sort keys, its empty rows last in both directions; in a column of text or
  integers the dash sits where the text does, at the left or the column's
  `ColumnSpec(align)`. A custom `cell` still gets `missing` and `nothing` as
  they are. `master_detail_table` and `master_detail_pair` make a bare
  `missing` among the master cells the same empty number cell (it was loose
  text outside any cell); a bare `nothing` stays no cell, as HTMX drops a
  `nothing` child. A `SemanticTable`'s Markdown shows the dash too, and its
  tab-separated text writes an empty field (three in an interval column).

## 0.1.122

- A `semantic_app(…; presentation=:tabs)` page can compute a result in the
  browser. `@browser(name) = browser_module(file, entry)` gives a property an
  ES module that computes it from the inputs, in the contract
  `ReactiveKernels.js_source` emits (positional arguments named by its
  `INPUTS`, a named tuple returned as an object, errors named by their Julia
  exception); `browser_module(; source, entry)` takes the module's text. In a
  view, `bound(x)`, `bound(x.output)`, `bound(x.output[i])` and `bound(a)` (a
  `@param`), with `digits=`, show such a value; `bound(x; columns)` is a table
  for a plot, whose element takes `bound_columns_attrs(...)`. A result reading
  such a property is computed and redrawn in the browser with no request: the
  page carries its view for each value of the finite inputs it reads, the
  property's module and the data the module takes. A module error is shown in
  the result. So the page follows its inputs as a static export and offline.
- `export_site` refuses a page with such a result where it would show
  something stale, naming each part: a view showing an input outside `bound`,
  a result that reads inputs and computes nothing in the browser, a control the
  server draws again.
- A `presentation=:tabs` page applies the inputs its address names to its
  controls when it loads, so a static page's shared link reopens them; where
  the server already did, nothing changes.
- A `@relevant` condition comparing arithmetic of `@param`s (`a * b > 10`) is
  evaluated in the browser instead of re-rendering the control from the server.
- With DynamicObjects 0.5.21, which removed the private helper HTMXObjects read
  an operation's dependencies with, a `presentation=:tabs` page treated every
  operation as reading every input: all inputs went to the sidebar and every
  result was asked again on any change. Its dependencies are read again.

## 0.1.121

- `HTMXObjects.page_report()` says whether the Markdown being written is for a
  report. It is `true` while `pdf_report(value, …)` writes the value's
  Markdown, and inside `dispatch(…; report=true)` and
  `to_markdown_string(x; report=true)`, which take the new keyword. A
  `dispatch` or `to_markdown_string` made inside a report keeps it unless it
  passes `report=false`; live requests, `?plain` and `?markdown` reads, static
  exports and code outside any request read `false`. The flag reaches
  `@queued` bodies on a worker process and requests forwarded to another
  service slice.
- `report_view(content, report)` shows `content` in HTML and in ordinary
  Markdown reads, and `report` in a report's Markdown (`nothing` shows
  nothing there). Chrome is stripped from whichever view is shown. A figure
  can be an interactive plot in the browser, a summary in `?plain` and a
  picture in a PDF, and a control can stay out of a report without leaving
  `?plain`.

## 0.1.120

- `pdf_report` writes PDF/A-2a, the archival standard, besides PDF/UA-1:
  the file embeds its fonts, a colour profile and its metadata, and declares
  both standards in its XMP metadata, which `pdf_report` checks after
  rendering. `archival=` picks another PDF/A level Typst writes with PDF/UA-1
  (`"a-3a"`, `"a-2u"`, `"a-3u"`, `"a-2b"`, `"a-3b"`), or `nothing` for
  PDF/UA-1 alone; any other value is an `ArgumentError` before Quarto runs.
  Before, every report was PDF/UA-1 only, and `metadata=` could not change
  the standard. **Behaviour change:** PDF/A refuses two things PDF/UA-1 alone
  accepts, so a report holding a CMYK image (any PDF/A level) or a character
  from Unicode's private use area, such as an icon font's glyph (the `a`
  levels), now fails with Typst's message and a hint: convert the image to
  RGB, pass `archival="a-2u"` for the character, or `archival=nothing`.
  veraPDF 1.30.3 passes the default on `--flavour ua1` and `--flavour 2a`.

## 0.1.119

- `number_domain(lower .. upper; log, step, digits, unit)` declares, in a
  number input's `@options`, which numbers it takes and how a reader picks
  one. `semantic_app` and `operation_form` draw it as a slider with a number
  field beside it and the unit after it; a `log` domain spaces the slider
  evenly in ratio. A bare interval, `@options(x) = 0 .. 1`, is the same domain
  without settings. A submitted number outside the interval answers 400 at its
  field, for `@param`s, operation arguments and JSON bodies. Before, an
  interval `@options` was ignored: any number was accepted and the field had
  no bounds. A form value outside the range recovers the default, as an
  unavailable choice does.
- `number_record(domain)` gives the domain as plain data, and each generated
  control carries it as JSON in `data-htmxo-number`, for page scripts that
  compute in the browser.
- `ninput(nv; domain)` draws the same control by hand. The `htmx()` shell
  carries the new `number_control_script()`, which keeps the slider and the
  field on one value; the field alone still works without it.

## 0.1.118

- A `tabset`'s default `id` also reads what the call names the tabset by: its
  tab bar's `label`, its `url_param` and its tabs' `names`. So two tabsets with
  the same tabs and panels that a page tells apart by `label` (one model view in
  two cards) get ids of their own, and each tab's `aria-controls` names its own
  panel instead of the first card's. A tabset that passes none of them, or the
  default `url_param="tab"`, keeps the id it had. Which tab is open (`active`)
  and `preload` do not count. Tabsets alike in all of it still share an id;
  give them a `label` or an `id` of their own.

## 0.1.117

- An HTMX read whose answer swaps nowhere (`hx-swap="none"`) is answered with
  its finished result under every `OperationPolicy`, as a swap-less mutation
  already was: a progress poller in it would never poll. The page's
  `mutation_poll_script()` now declares the swap (`HTMXO-Swap`) on `GET`s too;
  a read that does not declare it polls as before. So `choice_list(nv, url)`
  loads its options from a slow route under the default `:auto` policy, where
  the list used to read the poller as a failed request; the options route
  needs no `@direct`.

## 0.1.116

- `choice_list(nv, url)` loads a long or shared option list from an address
  instead of carrying it in the page, and the new `choice_options(options)`
  answers that address with the rows an inline list draws. The page carries
  only the chosen option, as a row of the list, so the field shows, submits,
  validates and reads in Markdown before any request. The list asks the
  address when the reader first points at or focuses it, at the latest when it
  opens; every list on the page naming the same address shares one request and
  one parsed answer. A required list with nothing chosen still refuses an empty
  submit, and a failed load says so in the list and is asked again on the next
  open. A static export maps the address as a fragment. Inline
  `choice_list(nv, options)` is unchanged.

## 0.1.115

- The generated Services page preserves each request's `X-Forwarded-Prefix`
  in its refresh link, so observations can be refreshed behind a path-stripping
  reverse proxy.

## 0.1.114

- `dispatch(...; body=req.body)` accepts HTTP.jl 2's buffered `EmptyBody`
  and `BytesBody`, so a plain `HTTP.serve!` handler can forward empty, form
  and binary requests directly. Dispatch copies the unread bytes without
  consuming the original body. String and byte-vector inputs remain supported.

## 0.1.113

- Service plans include resource ownership, guarded operations and public/internal
  exposure in their descriptor. `service_topology` projects service blocks and
  grouped forwarding connections. The reflection explorer has a compact Services
  view, also available through `ReflectionRoutes(; plan)`.
- `ServiceRuntime` collects bounded per-operation and per-destination request,
  failure and latency summaries by default (`metrics=false` opts out).
  `service_observations` reads local or authenticated peer snapshots with process
  generation IDs and explicit failure states. `mount_service_monitor!` adds a
  protected Services page and JSON endpoints, readable while draining;
  `service_topology_view` embeds the same view with supplied observations.

## 0.1.112

- A `Records` card has a fold control, the disclosures' chevron as the first
  button in its head (`aria-expanded`, `aria-controls` naming its fields,
  accessible name `Fields`, German `Felder`: the new `ErrorTexts` text
  `record_fields`). Every card starts open. A folded card is its on/off box,
  its label and a summary of its values in field order: a choice by its
  option's label, a number after its field's label (`Age (years): 50`), a
  checked box by its label, other text as entered, leaving out fields that
  do not apply (`@relevant`); its fields, Duplicate and Remove give way until
  it is unfolded. The fold changes no input, result or page address (the
  fields are hidden by a stylesheet rule, not `hidden`). A new or duplicated
  card opens, a fold follows its card when the cards are renumbered and when
  the form's controls are drawn again, and a reload opens every card.
  (`cb10946`)
- A pill's option help (`radio_group`, a generated choice) is a
  `span.htmxo-option-help` after the option's label, which it was in the same
  text node before; it reads as before.

## 0.1.111

- An input section (`semantic_app(…; presentation=:tabs, sections)`) that
  holds one input whose label reads as the section's heading (ignoring case
  and surrounding space) shows that text once: the input's own legend, or the
  text its `<label>` starts with, stays its accessible name but is not shown
  (class `htmxo-heading-named`). This holds after the input refreshes. A
  checkbox's label, a label that reads otherwise, a section of several inputs
  and an app's `semantic_control` override are unchanged.

## 0.1.110

- `Records` cards are compact and show every field: a card field's docstring
  help text, the same in every card, is shown once under the cards after the
  field's label (each card's field names it in `aria-describedby`; it hides
  while the field applies to no card), while a computed `@help` stays in each
  card. Inside a card, fields sit closer, inputs are lower, pills are smaller,
  and a two-pill choice may share a row with a short field. A
  `semantic_control` override in a card receives `default` without the
  docstring's help text. (`10311f9`)

## 0.1.109

- `@resets(input) = source` (or a tuple of source inputs) restores a generated
  form input's current default when a named source changes. Reader overrides
  are cleared before controls, results and the page address refresh; later
  edits persist until another source change. Initial explicit URL parameters
  and direct requests retain their values. A delayed refresh preserves an edit
  made after it started. (`e81f9f8`)

## 0.1.108

- Vector choices render as checkbox pills up to `radio_max` and a searchable
  checkbox popover above it, also available as `choice_list(; multiple=true)`.
  The closed field shows the selected count and complete, wrapping labels;
  toggling keeps the popover open. Required groups need one enabled selection.
- Promoted vector `@param` controls retain their multiple-choice domain instead
  of becoming radios. Repeated values, filtered selections and explicit empty
  selections survive submission, dependent refreshes and page reloads. In query
  strings and form bodies, `name=` now means an empty vector; an omitted name
  still uses its default, and scalar blank handling is unchanged.
- Records vector fields and `set_inputs` retain complete selections, including
  an explicit empty selection.
- Choice-list Markdown includes every selected label. Built-in English and
  German `ErrorTexts` include `choice_selected` with a `{count}` placeholder.

## 0.1.107

- Generated single-choice controls with no enabled default remain unselected
  while dependent defaults, options and relevance conditions read the
  parameter's declared default. Empty option lists no longer replace a typed
  parameter with `nothing` while rendering a semantic application page.

## 0.1.106

- Generated single-choice controls recover a removed or disabled selection
  using the current declared default. Still-offered selections stay explicit;
  recovered computed defaults follow their inputs again. Without an enabled
  default the control stays unselected. Controls, hidden inputs and initial
  result URLs use the same resolved choice; direct execution keeps validating
  submitted values. Results and the page address wait for dependent controls
  to finish refreshing, including when that takes longer than the debounce.

## 0.1.105

- Generated semantic forms evaluate bare-identifier `@param` defaults, including
  imported constants and references to other inputs, instead of displaying or
  submitting the identifier's name. Explicit values still override defaults,
  and defaults that read another input follow its changes.

## 0.1.104

- A vector `@param` with `@options` keeps its declared vector type when a
  query or form submits one selection. Repeated selections resolve each
  option against the current domain, including object-valued options;
  unavailable or unknown selections answer 400.

## 0.1.103

- Bind `application/json` object fields automatically to POST/PUT/PATCH keywords
  and `@param`, including worker requests and keyword splats. Native JSON values
  use JSON.jl's typed conversion; explicit null and empty values override query
  fallback. Malformed bodies and rejected values answer 400.
- Include JSON request bodies and nullable types in OpenAPI descriptions.
- **Breaking:** JSON field names now participate in `__undeclared_params__`.
  Declare or allow intentionally accepted fields in apps using `:refuse`.

## 0.1.102

- `serve` flushes stderr after its readiness message, so Julia's default logger
  exposes `Serving on` immediately when output is redirected to a regular file,
  in both blocking and asynchronous modes. Custom loggers retain their own
  filtering and output handling.

## 0.1.101

- Extract overlapping, non-exhaustive `ServiceSlice` selections from one
  application. `service_plan` separates public, internal, forwarded and
  compile-only operations, preserves mount/input context, and uses DynamicObjects
  0.5.19 declaration selections to explain local requirements and unresolved reads.
- `ServiceRuntime` uses isolated HTTP routers and explicit peer boundaries, with
  shared policy, identity/context propagation and resource-owner validation.
  The first transport is blocking and buffered; `drain_service!` keeps admitted
  work owned by its process while rejecting new requests during replacement.
- Selectively compile handlers without executing their bodies. The runnable
  ordered-stream example verifies colocated/split parity and reader replacement
  while the writer keeps its PID, state and cache; measurements include both
  split processes rather than inferring savings from route counts.

- Documentation is organized into Start, Guides, Examples and Reference.
  The landing page and guides execute their Julia examples during the build.
- The sample-browser example renders its actual response and checks the selected
  records. Public exports are grouped by task and checked for reference coverage.
- Documentation builds reject warnings and no longer depend on recorded app
  embeds. The docs workflow follows the development branch used by the package.

- `JSONResponse{T,Status}` declares a JSON route's HTTP status and generated
  OpenAPI response entry together, for example `JSONResponse{CreatedItem,201}`
  for a POST that creates an item. Return the plain value; projection still
  follows `T`. `JSONResponse{T}` and `JSONResponse(value)` keep their 200 defaults,
  and finished responses returned by the body still pass through unchanged.

## 0.1.100

- A `@param` whose default is computed from other inputs
  (`@param threshold::Float64 = criterion.threshold`, `criterion` reading `output`)
  shows the value it computes in every generated control, and follows it until the
  reader sets it. A number or text field and the hidden inputs of a generated form
  carried the default's source text (`value="criterion.threshold"`), which the page
  then sent and the view refused with 400; the controls of an option domain showed the
  value, but kept the one computed for the inputs the page opened with. Now a control
  that shows its computed default is marked `data-htmxo-follows`, the page sends no
  marked field and no hidden copy of it (the server computes the default for the
  inputs sent), and its control is drawn again when an input the default reads
  changes. A value the reader types or chooses, one the page address names, one
  `values=` gives and one `set_inputs` sets is sent as before. The page address keeps
  such an input once the reader sets it, even at the value its default computes
  (`data-htmxo-address` gives it `null`); a computed default that reads no input
  (`@param fit = first(fits)`) keeps the value it computes there, as before.
  `semantic_refresh_script` and `semantic_follow_script` do this; a hand-built
  `<head>` includes both, as before.

## 0.1.99

- `ColumnSummary` accepts interval values for summaries with bounded inputs.
  Rendering preserves the range, including signed ranges, in HTML, Markdown
  and CSV. Empty intervals and unsupported interval arithmetic are rejected.
- Numeric formatting accepts an explicit significant-digit budget for summary
  cells, with display and sorting based on the underlying value.
