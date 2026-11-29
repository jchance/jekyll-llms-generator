# frozen_string_literal: true

require "cgi"
require "uri"

module Jekyll
  module LlmsTxt
    # Turns Liquid-resolved page source (Markdown, HTML, or a mix of both)
    # into clean Markdown-ish plain text for llms-full.txt.
    #
    # Fenced code blocks and inline code are kept verbatim. Block-level HTML is
    # mapped back to Markdown (headings, paragraphs, lists, links, <pre> blocks),
    # any other tag is dropped, and entities are decoded. No dependencies beyond
    # the Ruby standard library.
    module Text
      BLOCK = "\u0002"
      INLINE = "\u0003"
      TAG = %r{</?[a-zA-Z][a-zA-Z0-9:-]*(?:\s[^<>]*)?/?>}.freeze
      ENTITIES = {
        "&nbsp;" => " ", "&ndash;" => "–", "&mdash;" => "—",
        "&hellip;" => "…", "&lsquo;" => "‘", "&rsquo;" => "’",
        "&ldquo;" => "“", "&rdquo;" => "”", "&copy;" => "©",
        "&apos;" => "'"
      }.freeze

      class << self
        # source   - String, after Liquid has run.
        # html     - true when the source is HTML rather than Markdown.
        # resolver - optional callable that turns a relative href into an
        #            absolute URL.
        def to_text(source, html: false, resolver: nil)
          store = []
          text = source.to_s.gsub("\r\n", "\n").delete(BLOCK + INLINE)

          text = stash_fences(text, store) unless html
          text = stash_pre_blocks(text, store)
          text = text.gsub(/[ \t]*\n[ \t]*/, " ") if html
          text = stash_inline_code(text, store)
          text = convert_html(text)
          text = decode_entities(text)
          text = clean_markdown(text, resolver) unless html
          text = absolutize_links(text, resolver) if resolver
          text = tidy_whitespace(text, html)
          restore(text, store)
        end

        # Plain one-line text for descriptions: no Markdown or HTML syntax.
        def plain(text)
          t = to_text(text, html: false)
          t = t.gsub(/!\[[^\]]*\]\([^)]*\)/, "")
               .gsub(/\[([^\]]*)\]\([^)]*\)/, '\1')
               .gsub(/^\s{0,3}\[[^\]]+\]:.*$/, "")
               .gsub(/[*_`~]+/, "")
          t.gsub(/\s+/, " ").strip
        end

        private

        def stash(store, value, kind = BLOCK)
          store << value
          "#{kind}#{store.length - 1}#{kind}"
        end

        def stash_fences(text, store)
          out = []
          fence = nil
          buf = []
          text.each_line do |line|
            if fence
              buf << line
              closer = /\A[ \t]{0,3}#{Regexp.escape(fence[0])}{#{fence.length},}[ \t]*\n?\z/
              if closer.match?(line)
                out << stash(store, buf.join.chomp) << "\n"
                fence = nil
                buf = []
              end
            elsif (m = line.match(/\A[ \t]{0,3}(`{3,}|~{3,})/))
              fence = m[1]
              buf = [line]
            else
              out << line
            end
          end
          out << stash(store, buf.join.chomp) unless buf.empty?
          out.join
        end

        def stash_pre_blocks(text, store)
          text.gsub(%r{<pre\b([^>]*)>(.*?)</pre>}mi) do
            attrs = Regexp.last_match(1)
            inner = Regexp.last_match(2)
            lang = code_language(attrs) || code_language(inner[/<code\b([^>]*)>/i, 1].to_s)
            code = CGI.unescapeHTML(inner.gsub(TAG, "")).gsub(/\A\n+|\s+\z/, "")
            stash(store, "```#{lang}\n#{code}\n```")
          end
        end

        def code_language(attrs)
          attrs[/language-([\w+#.-]+)/, 1] || attrs[/data-lang\s*=\s*["']([\w+#.-]+)["']/, 1]
        end

        def stash_inline_code(text, store)
          text.gsub(/(?<!`)(`+)(?!`)([^\n]+?)(?<!`)\1(?!`)/) do
            stash(store, Regexp.last_match(0), INLINE)
          end
        end

        def convert_html(text)
          return text unless text.include?("<")

          t = text.gsub(/<!--.*?-->/m, "")
                  .gsub(%r{<(script|style|noscript)\b.*?</\1>}mi, "")
          t = t.gsub(%r{<a\b([^>]*)>(.*?)</a>}mi) { link_from_tag(Regexp.last_match(1), Regexp.last_match(2)) }
          t = t.gsub(/<img\b[^>]*>/i) { image_from_tag(Regexp.last_match(0)) }
          t = t.gsub(%r{<h([1-6])\b[^>]*>(.*?)</h\1>}mi) do
            "\n\n#{'#' * Regexp.last_match(1).to_i} #{inline(Regexp.last_match(2))}\n\n"
          end
          t = t.gsub(/<li\b[^>]*>/i, "\n- ")
               .gsub(%r{</li>}i, "")
               .gsub(/<br\s*\/?>/i, "\n")
               .gsub(%r{</t[dh]>}i, " | ")
               .gsub(%r{</?(?:p|div|section|article|aside|main|header|footer|nav|ul|ol|dl|dt|dd|blockquote|table|thead|tbody|tr|figure|figcaption|details|summary|hr)\b[^>]*>}i, "\n\n")
          t = t.gsub(%r{<(https?://[^>\s]+)>}, '[\1](\1)')
          t.gsub(TAG, "")
        end

        def link_from_tag(attrs, inner)
          href = attr(attrs, "href")
          label = inline(inner)
          return label if href.nil? || href.empty?
          return "" if label.empty?

          "[#{label}](#{href})"
        end

        def image_from_tag(tag)
          src = attr(tag, "src")
          return "" if src.nil? || src.empty?

          "![#{attr(tag, 'alt')}](#{src})"
        end

        def attr(attrs, name)
          attrs[/\b#{name}\s*=\s*(?:"([^"]*)"|'([^']*)')/i, 1] ||
            attrs[/\b#{name}\s*=\s*(?:"([^"]*)"|'([^']*)')/i, 2]
        end

        def inline(html)
          html.gsub(TAG, "").gsub(/\s+/, " ").strip
        end

        def decode_entities(text)
          t = text.gsub(/&[a-z]+;/i) { |e| ENTITIES.fetch(e.downcase, e) }
          CGI.unescapeHTML(t)
        end

        def clean_markdown(text, _resolver)
          text.gsub(/^[ \t]*\{:[^}\n]*\}[ \t]*\n?/, "")
              .gsub(/\{:[^}\n]*\}/, "")
        end

        def absolutize_links(text, resolver)
          t = text.gsub(/(!?\[[^\]\n]*\])\(\s*<?([^)\s>]+)>?((?:\s+"[^"]*")?)\s*\)/) do
            "#{Regexp.last_match(1)}(#{resolver.call(Regexp.last_match(2))}#{Regexp.last_match(3)})"
          end
          t.gsub(/^([ \t]{0,3}\[[^\]\n]+\]:[ \t]*)(\S+)/) do
            "#{Regexp.last_match(1)}#{resolver.call(Regexp.last_match(2))}"
          end
        end

        def tidy_whitespace(text, html)
          lines = text.split("\n", -1).map { |l| html ? l.gsub(/[ \t]+/, " ").strip : l.rstrip }
          lines.join("\n").gsub(/\n{3,}/, "\n\n")
        end

        def restore(text, store)
          t = text.gsub(/\n*#{BLOCK}(\d+)#{BLOCK}\n*/) { "\n\n#{store[Regexp.last_match(1).to_i]}\n\n" }
          t = t.gsub(/#{INLINE}(\d+)#{INLINE}/) { store[Regexp.last_match(1).to_i] }
          t.strip
        end
      end
    end
  end
end
