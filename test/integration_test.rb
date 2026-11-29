# frozen_string_literal: true

require "minitest/autorun"
require "minitest/mock"
require "jekyll"
require "tmpdir"
require "fileutils"
require_relative "../lib/jekyll-llms-generator"

Jekyll.logger.log_level = :error

class CiteTag < Liquid::Tag
  def render(_context)
    %(<cite><a href="/sources/smith/">Smith</a></cite>)
  end
end
Liquid::Template.register_tag("cite", CiteTag)

# Emits its text once per render, tracking that in the Liquid registers the
# way asset-injecting tags do (a script or stylesheet printed once per page).
class OncePerRenderTag < Liquid::Tag
  def render(context)
    return "" if context.registers[:once_per_render_emitted]

    context.registers[:once_per_render_emitted] = true
    "once ok"
  end
end
Liquid::Template.register_tag("once_per_render", OncePerRenderTag)


# Stateful, like a numbered citation tag: every render advances a class-level
# counter and prints it. One Liquid render per document gives 1, 2, 3...
class CounterTag < Liquid::Tag
  @count = 0
  class << self
    attr_accessor :count
  end

  def render(_context)
    self.class.count += 1
    "n#{self.class.count}n"
  end
end
Liquid::Template.register_tag("counter", CounterTag)

class LlmsTxtIntegrationTest < Minitest::Test
  LAYOUT = <<~HTML
    <!DOCTYPE html>
    <html><head><title>{{ page.title }}</title></head>
    <body><nav>NAVIGATION</nav>{{ content }}</body></html>
  HTML

  POST = <<~MD
    ---
    title: "Liquid Post"
    layout: default
    date: 2026-01-02
    ---
    Intro paragraph with {% cite %} and a [relative link](/about/).

    ## First heading

    {% include note.html who="Ada" %}

    - item one
    - item two

    ```ruby
    puts "hi" if 1 < 2
    ```

    Site title is {{ site.title }}.
  MD

  def setup
    @tmp = Dir.mktmpdir("llms-test")
  end

  def teardown
    FileUtils.remove_entry(@tmp)
  end

  def build(files, config = {})
    src = File.join(@tmp, "src")
    files.each do |path, body|
      full = File.join(src, path)
      FileUtils.mkdir_p(File.dirname(full))
      File.write(full, body)
    end
    base = {
      "source" => src, "destination" => File.join(@tmp, "dest"),
      "url" => "https://example.com", "title" => "Example", "quiet" => true,
      "plugins" => [], "future" => true,
      "llms_txt" => { "full" => true, "sections" => [{ "title" => "Posts", "collection" => "posts" }] }
    }
    Jekyll::Site.new(Jekyll.configuration(base.merge(config))).tap(&:process)
  end

  def dest(path)
    File.read(File.join(@tmp, "dest", path))
  end

  def dest?(path)
    File.exist?(File.join(@tmp, "dest", path))
  end

  def standard_files(extra = {})
    {
      "_layouts/default.html" => LAYOUT,
      "_includes/note.html" => %(<p>Note from {{ include.who }}.</p>\n),
      "_posts/2026-01-02-liquid-post.md" => POST
    }.merge(extra)
  end

  # 1
  def test_full_text_is_rendered_clean_markdown
    build(standard_files)
    full = dest("llms-full.txt")
    refute_match(/\{%|\{\{|%\}|\}\}/, full)
    refute_match(/<[a-z\/]/i, full)
    refute_includes full, "NAVIGATION"
    assert_includes full, "### [Liquid Post](https://example.com/2026/01/02/liquid-post.html)"
    assert_includes full, "[Smith](https://example.com/sources/smith/)"
    assert_includes full, "[relative link](https://example.com/about/)"
    assert_includes full, "\n\n## First heading\n\n"
    assert_includes full, "Note from Ada."
    assert_includes full, "\n- item one\n- item two\n"
    assert_includes full, %(```ruby\nputs "hi" if 1 < 2\n```)
    assert_includes full, "Site title is Example."
    assert_includes full, "\n---\n"
  end

  def test_baseurl_is_kept_in_relative_links
    build(standard_files, "baseurl" => "/blog")
    full = dest("llms-full.txt")
    assert_includes full, "[relative link](https://example.com/blog/about/)"
    assert_includes full, "(https://example.com/blog/2026/01/02/liquid-post.html)"
  end

  def test_body_is_skipped_with_a_warning_when_nothing_was_captured
    # .txt pages are not matched by the capture converter, so there is no
    # rendered source for the body. The build must carry on without it.
    config = { "llms_txt" => { "full" => true, "sections" => [{ "title" => "Pages", "pages" => ["/notes.txt"] }] } }
    build(standard_files("notes.txt" => "---\ntitle: Notes\n---\nplain text\n"), config)
    full = dest("llms-full.txt")
    assert_includes full, "### [Notes](https://example.com/notes.txt)"
    refute_includes full, "plain text"
  end

  # llms-full.txt must not disturb Jekyll's own render of the page: a tag that
  # prints something once per render still has to print it.
  def test_extra_liquid_pass_leaves_no_state_for_the_real_render
    files = standard_files(
      "_posts/2026-01-04-once.md" => "---\ntitle: Once\ndate: 2026-01-04\n---\nA {% once_per_render %} B {% once_per_render %} C\n"
    )
    build(files)
    assert_equal 1, dest("2026/01/04/once.html").scan("once ok").length
    assert_includes dest("llms-full.txt"), "A once ok B  C"
  end

  # Stateful tags advance once per document, so pages and llms-full.txt agree.
  def test_stateful_tag_is_rendered_once_per_document
    CounterTag.count = 0
    files = standard_files(
      "_posts/2026-01-04-first.md" => "---\ntitle: First\ndate: 2026-01-04\n---\nCount {% counter %} here.\n",
      "_posts/2026-01-05-second.md" => "---\ntitle: Second\ndate: 2026-01-05\n---\nCount {% counter %} there.\n"
    )
    build(files)
    pages = { "First" => dest("2026/01/04/first.html")[/n(\d+)n/, 1], "Second" => dest("2026/01/05/second.html")[/n(\d+)n/, 1] }
    assert_equal %w[1 2], pages.values.sort
    assert_equal 2, CounterTag.count
    full = dest("llms-full.txt")
    pages.each do |title, n|
      section = full[/### \[#{title}\].*?\n---\n/m]
      assert_includes section, "Count n#{n}n", "#{title} body should match its page"
    end
  end

  # A page that prints other posts' excerpts renders them (through the same
  # converters) while its own Liquid runs. That must not become its body.
  def test_nested_excerpt_render_is_not_recorded_as_the_outer_body
    files = standard_files(
      "_posts/2026-01-04-with-excerpt.md" => "---\ntitle: With Excerpt\ndate: 2026-01-04\n---\nEXCERPT-TEXT here.\n\nSecond paragraph.\n",
      "index.md" => "---\nlayout: default\ntitle: Home\n---\nOuter start.\n\n{% for post in site.posts %}{{ post.excerpt }}{% endfor %}\n\nOuter end.\n"
    )
    config = { "llms_txt" => { "full" => true, "sections" => [
      { "title" => "Pages", "pages" => ["/"] },
      { "title" => "Posts", "collection" => "posts" }
    ] } }
    build(files, config)
    full = dest("llms-full.txt")
    home = full[/### \[Home\].*?\n---\n/m]
    assert_includes home, "Outer start."
    assert_includes home, "Outer end."
    assert_includes home, "EXCERPT-TEXT here."
    refute_includes home, "Second paragraph"
    post = full[/### \[With Excerpt\].*?\n---\n/m]
    assert_includes post, "Second paragraph."
  end

  # The converter must not change output extensions, permalinks or content.
  def test_capture_converter_leaves_every_output_untouched
    files = standard_files(
      "md-page.markdown" => "---\ntitle: MD Page\n---\n# Hi\n",
      "html-page.html" => "---\ntitle: HTML Page\n---\n<h2>Head</h2><p>Body {{ site.title }}</p>\n",
      "assets/main.scss" => "---\n---\n$c: red;\na { color: $c; }\n",
      "feed.xml" => "---\n---\n<feed>{{ site.title }}</feed>\n",
      "data.json" => "---\n---\n{\"t\": \"{{ site.title }}\"}\n"
    )
    site = build(files)
    assert_includes dest("md-page.html"), "<h1 id=\"hi\">Hi</h1>"
    assert_includes dest("html-page.html"), "<p>Body Example</p>"
    assert_includes dest("assets/main.css"), "color: red"
    assert_equal "<feed>Example</feed>\n", dest("feed.xml")
    assert_equal "{\"t\": \"Example\"}\n", dest("data.json")
    assert_includes dest("2026/01/02/liquid-post.html"), "<h2 id=\"first-heading\">First heading</h2>"

    capture = Jekyll::Converters::LlmsTxtCapture
    %w[.scss .xml .json .txt .css].each do |ext|
      refute site.converters.any? { |c| c.is_a?(capture) && c.matches(ext) }, "#{ext} must not be matched"
    end
    exts = site.pages.to_h { |pg| [pg.name, pg.output_ext] }
    assert_equal ".html", exts["md-page.markdown"]
    assert_equal ".html", exts["html-page.html"]
    assert_equal ".css", exts["main.scss"]
    assert_equal ".xml", exts["feed.xml"]
    assert_equal ".json", exts["data.json"]
  end

  # A collection named "pages" fires :pages hooks for its documents as well as
  # :documents, so every hook runs twice for them.
  def test_collection_named_pages_is_captured_once
    files = standard_files("_pages/about.md" => "---\ntitle: About\npermalink: /about/\n---\nAbout {% counter %} body.\n")
    CounterTag.count = 0
    config = { "collections" => { "pages" => { "output" => true } },
               "llms_txt" => { "full" => true, "sections" => [{ "title" => "Pages", "pages" => ["/about/"] }] } }
    warnings = []
    Jekyll::LlmsTxt.stub(:warn, ->(m) { warnings << m }) { build(files, config) }
    assert_empty warnings
    assert_includes dest("llms-full.txt"), "About n1n body."
    assert_equal 1, CounterTag.count
  end

  def test_render_with_liquid_false_and_html_sources
    files = standard_files(
      "_posts/2026-01-04-raw.md" => "---\ntitle: Raw\ndate: 2026-01-04\nrender_with_liquid: false\n---\nLiteral {{ site.title }} stays.\n",
      "about.html" => "---\ntitle: About\n---\n<h2>Head</h2><p>Body {{ site.title }}.</p>\n"
    )
    config = { "llms_txt" => { "full" => true, "sections" => [
      { "title" => "Posts", "collection" => "posts" }, { "title" => "Pages", "pages" => ["/about.html"] }
    ] } }
    build(files, config)
    full = dest("llms-full.txt")
    assert_includes full[/### \[Raw\].*?\n---\n/m], "Literal {{ site.title }} stays."
    assert_includes full[/### \[About\].*?\n---\n/m], "## Head\n\nBody Example."
  end

  # 2 and 3
  def test_link_tag_uses_describedby_in_layout_pages_and_documents
    build(standard_files("index.md" => "---\nlayout: default\ntitle: Home\n---\nHi\n"))
    [dest("index.html"), dest("2026/01/02/liquid-post.html")].each do |html|
      assert_equal 1, html.scan('rel="describedby"').length
      assert_includes html, %(<link rel="describedby" href="/llms.txt" />\n</head>)
      refute_includes html, 'rel="ai"'
    end
  end

  def test_link_tag_respects_baseurl
    build(standard_files, "baseurl" => "/blog")
    assert_includes dest("2026/01/02/liquid-post.html"), %(href="/blog/llms.txt")
  end

  def test_link_tag_can_be_switched_off
    build(standard_files, "llms_txt" => { "link_tag" => false, "sections" => [] })
    refute_includes dest("2026/01/02/liquid-post.html"), "describedby"
    assert dest?("llms.txt")
  end

  def test_link_tag_is_not_added_when_one_already_exists
    page = "---\n---\n<html><head><link rel=\"describedby\" href=\"/llms.txt\"></head><body>x</body></html>"
    build(standard_files("own.html" => page))
    assert_equal 1, dest("own.html").scan("describedby").length
  end

  # 4
  def test_exclusions
    docs = {
      "_posts/2026-01-04-nosearch.md" => "---\ntitle: Robots\nrobots: \"noindex, follow\"\n---\nx\n",
      "_posts/2026-01-05-nositemap.md" => "---\ntitle: Sitemap\nsitemap: false\n---\nx\n",
      "_posts/2026-01-06-optout.md" => "---\ntitle: Optout\nllms_txt: false\n---\nx\n",
      "_notes/a.md" => "---\ntitle: Hidden note\n---\nx\n"
    }
    config = {
      "collections" => { "notes" => { "output" => false } },
      "llms_txt" => { "full" => true, "sections" => [
        { "title" => "Posts", "collection" => "posts" },
        { "title" => "Notes", "collection" => "notes" }
      ] }
    }
    build(standard_files(docs), config)
    txt = dest("llms.txt")
    assert_includes txt, "Liquid Post"
    %w[Robots Sitemap Optout].each { |t| refute_includes txt, "[#{t}]" }
    refute_includes txt, "Hidden note"
    refute_includes txt, "## Notes"
    refute_includes dest("llms-full.txt"), "Hidden note"
  end

  # 5
  def test_titles_are_escaped_and_have_fallbacks
    docs = {
      "_posts/2026-01-04-brackets.md" => "---\ntitle: \"Has [brackets] and more\"\ndate: 2026-01-04\n---\nx\n",
      "_posts/2026-01-05-no-title-here.md" => "---\ndate: 2026-01-05\n---\nx\n"
    }
    build(standard_files(docs))
    txt = dest("llms.txt")
    assert_includes txt, "- [Has \\[brackets\\] and more](https://example.com/2026/01/04/brackets.html)"
    assert_includes txt, "- [No Title Here](https://example.com/2026/01/05/no-title-here.html)"
    refute_includes txt, "[](" 
  end

  # 6
  def test_excerpt_description_never_renders_liquid
    excerpt = Class.new do
      def content
        "{% include broken.html %}Cited **sentence** with [a link](/x/). And more.\n\nSecond."
      end

      def output
        raise "excerpt was rendered"
      end
    end.new
    doc = Struct.new(:data, :url, :content, :excerpt).new({ "title" => "T", "excerpt" => excerpt }, "/t/", "", excerpt)
    site = Struct.new(:config).new({ "url" => "https://example.com", "baseurl" => "" })
    gen = Jekyll::LlmsTxtGenerator.new
    gen.instance_variable_set(:@site, site)
    item = gen.send(:doc_to_item, doc)
    assert_equal "Cited sentence with a link.", item[:description]
  end

  # 7
  def test_pages_match_collection_documents_and_missing_trailing_slash
    files = standard_files(
      "_docs/about.md" => "---\ntitle: About\npermalink: /about/\n---\nAbout body.\n",
      "plain.md" => "---\ntitle: Plain\npermalink: /plain/\n---\nPlain body.\n"
    )
    config = {
      "collections" => { "docs" => { "output" => true } },
      "llms_txt" => { "full" => true, "sections" => [
        { "title" => "Pages", "pages" => ["/about", "plain", "/plain/index.html"] }
      ] }
    }
    build(files, config)
    txt = dest("llms.txt")
    assert_includes txt, "- [About](https://example.com/about/)"
    assert_includes txt, "- [Plain](https://example.com/plain/)"
    assert_includes dest("llms-full.txt"), "About body."
  end

  # 8
  def test_no_config_key_means_no_output
    files = standard_files
    src = File.join(@tmp, "src")
    files.each do |path, body|
      full = File.join(src, path)
      FileUtils.mkdir_p(File.dirname(full))
      File.write(full, body)
    end
    cfg = Jekyll.configuration("source" => src, "destination" => File.join(@tmp, "dest"),
                               "url" => "https://example.com", "quiet" => true, "plugins" => [])
    Jekyll::Site.new(cfg).process
    refute dest?("llms.txt")
    refute dest?("llms-full.txt")
    refute_includes dest("2026/01/02/liquid-post.html"), "describedby"
  end

  def test_enabled_false_means_no_output
    build(standard_files, "llms_txt" => { "enabled" => false })
    refute dest?("llms.txt")
  end

  def test_full_is_off_by_default
    build(standard_files, "llms_txt" => { "sections" => [{ "title" => "Posts", "collection" => "posts" }] })
    assert dest?("llms.txt")
    refute dest?("llms-full.txt")
  end
end
