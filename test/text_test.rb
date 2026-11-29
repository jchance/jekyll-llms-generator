# frozen_string_literal: true

require "minitest/autorun"
require "jekyll"
require_relative "../lib/jekyll/llms_txt/text"

class LlmsTxtTextTest < Minitest::Test
  T = Jekyll::LlmsTxt::Text

  def test_html_is_reduced_to_text
    assert_equal "Hello World", T.to_text("<p>Hello <strong>World</strong></p>", html: true)
  end

  def test_scripts_and_styles_are_removed
    out = T.to_text("<p>Text</p><script>alert('xss')</script><style>a{}</style><p>More</p>", html: true)
    refute_includes out, "alert"
    refute_includes out, "a{}"
    assert_equal "Text\n\nMore", out
  end

  def test_entities_are_decoded
    assert_equal "& < > \" ' x y", T.to_text("&amp; &lt; &gt; &quot; &#39; x&nbsp;y", html: true)
  end

  def test_nil_returns_empty
    assert_equal "", T.to_text(nil)
  end

  def test_html_headings_lists_and_links_become_markdown
    html = '<h2 id="a">Title</h2><p>See <a href="/x/">the page</a>.</p><ul><li>One</li><li>Two</li></ul>'
    out = T.to_text(html, html: true, resolver: ->(h) { "https://e.com#{h}" })
    assert_equal "## Title\n\nSee [the page](https://e.com/x/).\n\n- One\n- Two", out
  end

  def test_pre_blocks_become_fences
    html = %(<div class="highlight"><pre><code class="language-ruby">puts &quot;hi&quot;\n  x = 1 &lt; 2\n</code></pre></div>)
    out = T.to_text(html, html: true)
    assert_equal %(```ruby\nputs "hi"\n  x = 1 < 2\n```), out
  end

  def test_markdown_fences_and_inline_code_are_untouched
    md = "Use `<div>` here.\n\n```html\n<p>a &amp; b</p>\n\n\n<b>x</b>\n```\n\nAfter."
    out = T.to_text(md)
    assert_includes out, "Use `<div>` here."
    assert_includes out, "```html\n<p>a &amp; b</p>\n\n\n<b>x</b>\n```"
    assert_includes out, "After."
  end

  def test_markdown_relative_links_become_absolute
    resolver = ->(h) { h.start_with?("/") ? "https://e.com#{h}" : h }
    out = T.to_text("A [link](/a/b/ \"t\") and ![img](/i.png) and [ext](https://x.org).\n\n[ref]: /r/", resolver: resolver)
    assert_includes out, "[link](https://e.com/a/b/ \"t\")"
    assert_includes out, "![img](https://e.com/i.png)"
    assert_includes out, "[ext](https://x.org)"
    assert_includes out, "[ref]: https://e.com/r/"
  end

  def test_inline_html_in_markdown_is_converted
    out = T.to_text("Quote: <cite><a href=\"/s/\">Smith</a></cite> said <em>hi</em>.", resolver: ->(h) { "https://e.com#{h}" })
    assert_equal "Quote: [Smith](https://e.com/s/) said hi.", out
  end

  def test_kramdown_attribute_lists_are_dropped
    assert_equal "Para\n\n## Head", T.to_text("Para\n{: .lead}\n\n## Head {#id}\n{: .x}\n").gsub(" {#id}", "")
  end

  def test_blank_lines_survive_between_blocks
    out = T.to_text("## A\n\nPara one.\n\n- a\n- b\n\nPara two.")
    assert_equal "## A\n\nPara one.\n\n- a\n- b\n\nPara two.", out
  end

  def test_plain_strips_markdown
    assert_equal "A bold link and code.", T.plain("A **bold** [link](/x) and `code`.")
  end
end
