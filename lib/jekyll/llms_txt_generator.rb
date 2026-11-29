# frozen_string_literal: true

require "jekyll"
require "jekyll/llms_txt/text"

module Jekyll
  # Per-build state shared between the generator and the render/write hooks.
  module LlmsTxt
    @states = {}.compare_by_identity

    class << self
      # The site's llms_txt settings, or nil when the plugin is off.
      # The plugin is opt-in: with no `llms_txt` key nothing is emitted.
      def config_for(site)
        raw = site.config["llms_txt"]
        return nil if raw.nil? || raw == false

        cfg = raw == true ? {} : raw
        return nil unless cfg.is_a?(Hash)
        return nil if cfg["enabled"] == false

        cfg
      end

      def state_for(site)
        @states[site]
      end

      def set_state(site, state)
        @states[site] = state
      end

      def clear_state(site)
        @states.delete(site)
      end

      # Stack of items being rendered, innermost last. Documents push in
      # :pre_render and pop in :post_convert, so a nested render of another
      # document cannot overwrite the outer one's capture.
      def capture_stack
        @capture_stack ||= []
      end

      # Called by the pass-through converter with Jekyll's own Liquid-resolved
      # source. Keeps the last value seen for the innermost item; the item's
      # own convert call is always the last one before its :post_convert.
      def record(content)
        frame = capture_stack.last
        frame[:content] = content if frame && frame[:wanted]
      end

      def warn(message)
        Jekyll.logger.warn("LlmsTxt:", message)
      end
    end
  end

  class LlmsTxtGenerator < Generator
    safe true
    priority :low

    def generate(site)
      @site = site
      @config = LlmsTxt.config_for(site)
      if @config.nil?
        LlmsTxt.clear_state(site)
        return
      end

      LlmsTxt.capture_stack.clear
      resolved = resolve_sections
      state = {
        generator: self,
        resolved: resolved,
        llms_txt: build_llms_txt(resolved),
        full: @config["full"] ? true : false,
        bodies: {}.compare_by_identity,
        wanted: {}.compare_by_identity
      }
      if state[:full]
        resolved.each { |_, items| items.each { |item| state[:wanted][item[:source]] = true if item[:source] } }
      end
      LlmsTxt.set_state(site, state)
    end

    # Builds llms-full.txt from the bodies the pre_render hook collected.
    def build_llms_full_txt(resolved, bodies)
      lines = header_lines

      resolved.each do |section, items|
        next if items.empty?

        lines << ""
        lines << "## #{section["title"]}"
        lines << ""
        items.each do |item|
          lines << format_item_full(item, bodies[item[:source]])
        end
      end

      lines.join("\n") + "\n"
    end

    # Cleans the Liquid-resolved source Jekyll's own render handed to the
    # pass-through converter into Markdown-ish text. No Liquid is evaluated
    # here. Returns nil (after a warning) when nothing was captured.
    def clean_body(item, source)
      if source.nil?
        LlmsTxt.warn("no rendered content captured for #{item_label(item)}; its body is left out of llms-full.txt")
        return nil
      end

      page_url = item.url
      LlmsTxt::Text.to_text(
        source,
        html: !markdown?(item),
        resolver: ->(href) { absolutize(href, page_url) }
      )
    rescue StandardError => e
      LlmsTxt.warn("skipped the body of #{item_label(item)} in llms-full.txt: #{e.class}: #{e.message.lines.first.to_s.strip}")
      nil
    end

    private

    def site_origin
      @site.config["url"].to_s.chomp("/")
    end

    def site_baseurl
      base = @site.config["baseurl"].to_s.chomp("/")
      base.empty? || base.start_with?("/") ? base : "/#{base}"
    end

    def site_base_url
      url = @site.config["url"].to_s.chomp("/")
      baseurl = @site.config["baseurl"].to_s.chomp("/")
      "#{url}#{baseurl}"
    end

    def absolutize(href, page_url)
      return href if href.empty? || href.start_with?("#", "//") || href.match?(/\A[a-z][a-z0-9+.\-]*:/i)

      if href.start_with?("/")
        base = site_baseurl
        path = base.empty? || href == base || href.start_with?("#{base}/") ? href : "#{base}#{href}"
        "#{site_origin}#{path}"
      else
        URI.join("#{site_origin}#{site_baseurl}#{page_url}", href).to_s
      end
    rescue URI::Error
      href
    end

    def markdown?(item)
      conv = item.site.find_converter_instance(Jekyll::Converters::Markdown)
      conv.matches(item.extname)
    rescue StandardError
      item.extname.to_s.match?(/\A\.(md|markdown|mkd|mkdn)\z/i)
    end

    def item_label(item)
      item.respond_to?(:relative_path) ? item.relative_path : item.url
    end

    def header_lines
      lines = []

      title = @config["title"] || @site.config["title"] || "Site"
      lines << "# #{title}"

      tagline = @config["tagline"] || @site.config["description"]
      lines << "\n> #{tagline}" if tagline && !tagline.empty?

      intro = @config["intro"]
      if intro && !intro.empty?
        lines << ""
        lines << intro.strip
      end

      lines
    end

    def resolve_sections
      (@config["sections"] || []).map { |section| [section, collect_section_items(section)] }
    end

    def build_llms_txt(resolved = resolve_sections)
      lines = header_lines

      # Link to full version if enabled, so crawlers can discover llms-full.txt
      if @config["full"]
        lines << ""
        lines << "[Full content version](#{site_base_url}/llms-full.txt)"
      end

      resolved.each do |section, items|
        next if items.empty?

        lines << ""
        lines << "## #{section["title"]}"
        items.each do |item|
          lines << format_item(item)
        end
      end

      lines.join("\n") + "\n"
    end

    def collect_section_items(section)
      items = []

      if section["collection"]
        items += items_from_collection(section["collection"], section["limit"])
      end

      if section["pages"]
        items += items_from_pages(section["pages"])
      end

      items
    end

    def items_from_collection(collection_name, limit = nil)
      docs = if collection_name == "posts"
               @site.posts.docs
             elsif @site.collections[collection_name]
               @site.collections[collection_name].docs
             else
               []
             end

      docs = docs.reject { |d| excluded?(d) }
      docs = docs.sort_by { |d| d.data["date"] || Time.now }.reverse
      docs = docs.first(limit) if limit

      docs.map { |d| doc_to_item(d) }
    end

    def items_from_pages(page_urls)
      candidates = @site.pages.to_a
      candidates += @site.documents.to_a if @site.respond_to?(:documents)

      Array(page_urls).filter_map do |url|
        wanted = normalize_url(url)
        found = candidates.find { |c| normalize_url(c.url) == wanted && !excluded?(c) }
        if found.nil?
          LlmsTxt.warn("no page or document found for #{url} (or it is excluded)")
          next
        end

        doc_to_item(found)
      end
    end

    # Treats /about, /about/ and /about/index.html as the same URL.
    def normalize_url(url)
      path = url.to_s.sub(/[?#].*\z/, "")
      path = "/#{path.sub(%r{\A/+}, "")}"
      path = path.sub(%r{/index\.html?\z}i, "/")
      path == "/" ? path : path.chomp("/")
    end

    def excluded?(doc)
      data = doc.data
      return true if data["llms_txt"] == false
      return true if data["sitemap"] == false

      robots = data["robots"]
      robots = robots.join(",") if robots.is_a?(Array)
      return true if robots.to_s.match?(/noindex/i)

      # Collections with `output: false` have no pages, so the URLs would 404.
      if doc.respond_to?(:collection) && doc.collection && !doc.collection.write?
        return true
      end

      false
    end

    def doc_to_item(doc)
      {
        title: title_for(doc),
        url: "#{site_base_url}#{doc.url}",
        description: description_for(doc),
        content: doc.content,
        source: doc
      }
    end

    def title_for(doc)
      title = doc.data["title"].to_s.strip
      title.empty? ? derived_title(doc) : title
    end

    # Used when a document has no title: slug, file name or URL segment.
    def derived_title(doc)
      slug = doc.data["slug"].to_s
      slug = nil if slug.empty?
      slug ||= begin
        segments = doc.url.to_s.sub(/[?#].*\z/, "").split("/").reject(&:empty?)
        segments.pop while segments.last.to_s.match?(/\Aindex(\.html?)?\z/i)
        segments.last.to_s.sub(/\.[a-z0-9]+\z/i, "")
      end
      return (@config["title"] || @site.config["title"] || "Home").to_s if slug.empty?

      slug.split(/[-_\s]+/).reject(&:empty?).map { |w| w[0].upcase + w[1..] }.join(" ")
    end

    def description_for(doc)
      raw = doc.data["description"] || doc.data["tagline"] || excerpt_text(doc)
      return nil unless raw

      cleaned = raw.to_s.strip.gsub(/\s+/, " ")
      return nil if cleaned.empty?

      # Use first sentence rather than a hard char truncation
      first_sentence = cleaned.match(/\A.+?[.!?](?:\s|$)/)
      first_sentence ? first_sentence[0].strip : cleaned
    end

    # Plain text from the excerpt's source. It never renders the excerpt, so a
    # Liquid error in it cannot abort the build; Liquid tags are stripped.
    def excerpt_text(doc)
      excerpt = doc.data["excerpt"]
      excerpt = doc.excerpt if excerpt.nil? && doc.respond_to?(:excerpt)
      return nil if excerpt.nil?

      source = excerpt.respond_to?(:content) ? excerpt.content : excerpt
      source = source.to_s.gsub(/\{%.*?%\}|\{\{.*?\}\}/m, "")
      paragraph = source.split(/\n\s*\n/).map(&:strip).find do |p|
        !p.empty? && !p.start_with?("#", "{:") && !p.match?(/\A\[[^\]]+\]:/)
      end
      paragraph ? LlmsTxt::Text.plain(paragraph) : nil
    rescue StandardError => e
      LlmsTxt.warn("could not build a description from the excerpt of #{doc.url}: #{e.message.lines.first.to_s.strip}")
      nil
    end

    def escape_link_text(text)
      text.to_s.gsub(/\s*\n\s*/, " ").gsub(/[\[\]]/) { |m| "\\#{m}" }
    end

    def escape_url(url)
      url.to_s.gsub(" ", "%20").gsub("(", "%28").gsub(")", "%29")
    end

    def format_item(item)
      line = "- [#{escape_link_text(item[:title])}](#{escape_url(item[:url])})"
      desc = item[:description]
      line += ": #{desc}" if desc && !desc.empty?
      line
    end

    def format_item_full(item, body = nil)
      lines = []
      lines << "### [#{escape_link_text(item[:title])}](#{escape_url(item[:url])})"
      desc = item[:description]
      lines << "" << "> #{desc}" if desc && !desc.empty?
      lines << "" << body if body && !body.empty?
      lines << "" << "---"
      lines.join("\n")
    end
  end

  # Pass-through converter. Jekyll runs every matching converter, in priority
  # order, on the content after Liquid and before layouts. This one runs first,
  # records what it is given for the item being rendered, and returns it
  # unchanged, so llms-full.txt reuses Jekyll's single Liquid render. It
  # returns nil from #output_ext, which Jekyll drops, so no page's output
  # extension or permalink changes. It only matches Markdown and HTML sources.
  module Converters
    class LlmsTxtCapture < Converter
      safe true
      priority :highest

      def matches(ext)
        e = ext.to_s.downcase
        return true if [".html", ".htm"].include?(e)

        @markdown_exts ||= @config["markdown_ext"].to_s.split(",").map { |x| ".#{x.strip.downcase}" }
        @markdown_exts.include?(e)
      end

      def output_ext(_ext)
        nil
      end

      def convert(content)
        LlmsTxt.record(content)
        content
      end
    end
  end

  Hooks.register [:pages, :documents], :pre_render do |item, _payload|
    state = LlmsTxt.state_for(item.site)
    next unless state

    # A document in a collection named "pages" fires the hook twice (as :pages
    # and as :documents), so don't push the same item twice in a row.
    next if LlmsTxt.capture_stack.last && LlmsTxt.capture_stack.last[:item].equal?(item)

    LlmsTxt.capture_stack.push(item: item, wanted: state[:wanted][item] ? true : false, content: nil)
  end

  Hooks.register [:pages, :documents], :post_convert do |item|
    state = LlmsTxt.state_for(item.site)
    next unless state

    stack = LlmsTxt.capture_stack
    idx = stack.rindex { |f| f[:item].equal?(item) }
    next if idx.nil?

    frame = stack[idx]
    stack.slice!(idx..-1)
    next unless frame[:wanted]

    body = state[:generator].clean_body(item, frame[:content])
    state[:bodies][item] = body if body
  end

  # Point crawlers at llms.txt from every rendered HTML page, as the llmstxt.org
  # spec recommends: <link rel="describedby" href="/llms.txt">.
  Hooks.register [:pages, :documents], :post_render do |item|
    cfg = LlmsTxt.config_for(item.site)
    next if cfg.nil? || cfg["link_tag"] == false
    next unless item.output_ext == ".html"

    output = item.output.to_s
    next unless output.match?(%r{</head>}i)
    next if output.match?(/rel=["']describedby["'][^>]*llms\.txt/i)

    base = item.site.config["baseurl"].to_s.chomp("/")
    base = "/#{base}" unless base.empty? || base.start_with?("/")
    tag = %(<link rel="describedby" href="#{base}/llms.txt" />)
    item.output = output.sub(%r{</head>}i) { "#{tag}\n</head>" }
  end

  Hooks.register :site, :post_write do |site|
    state = LlmsTxt.state_for(site)
    LlmsTxt.clear_state(site)
    next unless state

    files = { "llms.txt" => state[:llms_txt] }
    if state[:full]
      files["llms-full.txt"] = state[:generator].build_llms_full_txt(state[:resolved], state[:bodies])
    end

    files.each do |name, content|
      dest = site.in_dest_dir(name)
      FileUtils.mkdir_p(File.dirname(dest))
      File.write(dest, content)
    end
  end
end
