-- `pdf_report` runs this filter last, so that the PDF writes the quotes and
-- hyphens of a text as the page does.
--
-- Pandoc's Typst writer turns the typographic quotes “ ” ‘ ’ in text into
-- straight ones, for Typst to quote again by the document language. A German
-- „…“ keeps its „ but loses its “, which Typst then opens anew: „…„. And
-- ‚…‘ reads ‚…’. Straight quotes in the Markdown stay Pandoc's quotes, which
-- Typst quotes by `lang`.
--
-- It leaves a hyphen as it is, and Typst reads one as markup by what stands
-- around it: before a digit as the minus sign, but not after a bracket
-- (`-0.02 (-0.03 to 0.00)` printed `−0.02 (-0.03 to 0.00)`, and a bold `COVID`
-- with `-19` after it `COVID−19`), `-?` as a soft hyphen, which prints neither,
-- and the dash and hyphen of `-10–-5` as one long dash, without the sign.
--
-- So this filter hands those characters to Typst as raw text.
if not FORMAT:match('typst') then return {} end

local QUOTES = { [0x201C] = '“', [0x201D] = '”', [0x2018] = '‘', [0x2019] = '’' }
local HYPHEN = { [0x2D] = '\\-' }
-- The options Quarto's template sets as text. Others are Typst code, where an
-- escape is an error (`margin`) or another name (`papersize`).
local TEXT_OPTIONS = { 'title', 'subtitle', 'abstract', 'thanks', 'toc-title' }

-- The filter that writes each character of `raw` as the Typst text it names.
local function as_raw(raw)
  return {
    traverse = 'topdown',
    -- An image's description becomes its alt text, a string without raw text.
    Image = function(el) return el, false end,
    Str = function(el)
      local text, out, start = el.text, nil, 1
      for p, c in utf8.codes(text) do
        if raw[c] then
          out = out or {}
          if p > start then table.insert(out, pandoc.Str(text:sub(start, p - 1))) end
          table.insert(out, pandoc.RawInline('typst', raw[c]))
          start = p + #utf8.char(c)
        end
      end
      if not out then return nil end
      if start <= #text then table.insert(out, pandoc.Str(text:sub(start))) end
      return out
    end,
  }
end

function Pandoc(doc)
  doc = doc:walk(as_raw(QUOTES))
  doc.blocks = doc.blocks:walk(as_raw(HYPHEN))
  for _, key in ipairs(TEXT_OPTIONS) do
    local kind = pandoc.utils.type(doc.meta[key])
    if kind == 'Inlines' or kind == 'Blocks' then
      doc.meta[key] = doc.meta[key]:walk(as_raw(HYPHEN))
    end
  end
  return doc
end
