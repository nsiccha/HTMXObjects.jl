-- PDF/UA-1 requires alt text on every equation, and Pandoc's Typst writer
-- emits none, so Typst refuses the document. `pdf_report` runs this filter:
-- it wraps each equation in a scoped `set math.equation(alt: …)` that carries
-- the equation's TeX source.
if not FORMAT:match('typst') then return {} end

local function typst_string(s)
  return '"' .. s:gsub('\\', '\\\\'):gsub('"', '\\"'):gsub('\n', ' ') .. '"'
end

-- A ```math fence is display math in the browser (`render_markdown`); Pandoc
-- reads it as code. It runs first, so the formula gets its alt text below.
local function math_fence(el)
  if el.classes:includes('math') then
    return pandoc.Para({ pandoc.Math('DisplayMath', el.text) })
  end
end

-- Pandoc's Typst writer rounds a space it has no Typst name for down to whole
-- ems: `\!` (-1/6 em) becomes `#h(-1em)`, which overprints what stands before
-- it, and `\;` (5/18 em) becomes `#h(0em)`. So the two reach the writer as text
-- it cannot round, which is replaced in its output.
local NEG_THIN, THICK = 'HTMXOPDFNEGTHIN', 'HTMXOPDFTHICK'

local function marked_spaces(tex)
  -- A pair of backslashes is a line break, so only an odd run starts a command.
  return (tex:gsub('(\\+)([!;])', function(run, command)
    if #run % 2 == 0 then return nil end
    return run:sub(2) .. '\\text{' .. (command == '!' and NEG_THIN or THICK) .. '}'
  end))
end

-- TeX sets a symbol in braces as an ordinary symbol, and so does the browser
-- (KaTeX): `0{,}61` is the decimal comma 0,61, and `a{+}b` has no space around
-- its `+`. The writer drops the braces, so `0{,}61` printed 0, 61. Such a symbol
-- reaches the writer as text too, which is replaced by the symbol in Typst's
-- normal class. A group that is a command's argument (`\text{,}`, `\frac{+}{-}`)
-- is left alone.
local ORDINARY = 'HTMXOPDFORD'
local ORDINARY_NAMES = { [','] = 'COMMA', [';'] = 'SEMI', [':'] = 'COLON', ['+'] = 'PLUS',
                         ['-'] = 'MINUS', ['='] = 'EQ', ['<'] = 'LT', ['>'] = 'GT', ['*'] = 'AST' }
local ORDINARY_TYPST = { COMMA = '\\,', SEMI = '\\;', COLON = ':', PLUS = '+', MINUS = '-',
                         EQ = '=', LT = '<', GT = '>', AST = '*' }

-- Whether the `{` at `at` opens a group of its own: not an escaped brace, and
-- not the argument of a command or a later argument of one.
local function own_group(tex, at)
  local before = tex:sub(1, at - 1)
  if #before:match('\\*$') % 2 == 1 then return false end
  before = before:gsub('%s+$', '')
  if before:match('[%]}]$') then return false end
  local name = before:match('%a+$')
  return not (name and #before:sub(1, #before - #name):match('\\*$') % 2 == 1)
end

local function marked_ordinary(tex)
  return (tex:gsub('(){([,;:+%-=<>*])}', function(at, symbol)
    if not own_group(tex, at) then return nil end
    return '{\\text{' .. ORDINARY .. ORDINARY_NAMES[symbol] .. '}}'
  end))
end

local function typst_math(el)
  local function write(tex)
    local doc = pandoc.Pandoc({ pandoc.Plain({ pandoc.Math(el.mathtype, tex) }) })
    return (pandoc.write(doc, 'typst'):gsub('%s+$', ''))
  end
  -- The Typst of `tex` with its marks replaced, or nothing when a mark is left:
  -- a formula the writer cannot convert comes back as its source.
  local function unmarked(tex)
    local typ = write(tex)
      :gsub('upright%("' .. NEG_THIN .. '"%)', '#h(-1em/6)')
      :gsub('upright%("' .. THICK .. '"%)', 'thick')
      :gsub('upright%("' .. ORDINARY .. '(%u+)"%)', function(name)
        return 'class("normal", ' .. ORDINARY_TYPST[name] .. ')'
      end)
    if not typ:find('HTMXOPDF', 1, true) then return typ end
  end
  local spaced = marked_spaces(el.text)
  local ordinary = marked_ordinary(spaced)
  -- Keep the source clean when the writer cannot convert a formula: first
  -- without the ordinary marks (which `\text{…}` cannot hold), then unmarked.
  return (ordinary ~= spaced and unmarked(ordinary)) or unmarked(spaced) or write(el.text)
end

local function equation_alt(el)
  return pandoc.RawInline('typst',
    '#[#set math.equation(alt: ' .. typst_string(el.text) .. ');' .. typst_math(el) .. ']')
end

return { { CodeBlock = math_fence }, { Math = equation_alt } }
