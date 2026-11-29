# Changelog

All notable changes to this project will be documented in this file.

## [0.4.0] - 2026-11-28

### Fixed
- `llms-full.txt` bodies are now built from the page's content after Liquid has run, so raw `{% %}` and `{{ }}` tags no longer leak into the file, newlines are kept, and entries read as clean Markdown: `##` headings, blank-line separated paragraphs and lists, fenced code blocks, links as `[text](absolute-url)`, no HTML, entities decoded. The content comes from Jekyll's own single Liquid render, captured by a pass-through converter (highest priority, matches Markdown and HTML sources only, returns the content unchanged, contributes no output extension) and finalized in the `post_convert` hook. The plugin never renders Liquid a second time, so stateful tags such as numbered citations keep their numbering.
- If nothing was captured for an entry, a warning is logged and its body is left out of `llms-full.txt`.
- The description fallback no longer renders the excerpt, so a Liquid error there can't abort the build. It reads the excerpt source as plain text.
- The link to `llms.txt` is added to the final rendered output of every HTML page and document (`post_render`), so it works with layouts. Before, it only touched `site.pages` whose own source contained `</head>`. The href follows `baseurl`, and `link_tag: false` turns it off.
- Documents and pages are excluded when they have `sitemap: false`, a `robots` value containing `noindex`, or belong to a collection with `output: false`, as well as `llms_txt: false`.
- Titles are escaped for Markdown links (square brackets, newlines). A missing title falls back to one built from the slug or URL instead of `[](url)`.
- `pages:` entries now match documents in collections as well as pages, and no longer need the exact trailing slash.
- README said the description fell back to the first paragraph. It is the first sentence of it, and the README now says so.

### Changed
- The injected tag is now `<link rel="describedby" href="/llms.txt">`, the relation the llmstxt.org spec recommends. `rel="ai"` is not part of the spec and is no longer emitted.
- The plugin is opt-in: with no `llms_txt` key in `_config.yml` it writes no files and injects no tags. Sites that already have the block are unaffected.
- Requires Ruby 3.0 or newer and Jekyll 4.2 or newer (`post_convert` hook).
- `llms-full.txt` has a blank line after each section heading.

### Removed
- The unused `write_file` method.

### Added
- Test suite run by `bundle exec rake`, and a GitHub Actions workflow (Ruby 3.1, 3.2, 3.3).

## [0.3.1] - 2026-08-20

### Changed
- Repository renamed to match gem name: github.com/jchance/jekyll-llms-generator

## [0.3.0] - 2026-08-20

### Added
- When `full: true`, `llms.txt` now includes a `[Full content version](/llms-full.txt)` link in the header section so LLM crawlers can discover the full content file from the compact index

## [0.2.0] - 2026-08-20

### Changed
- `llms.txt`: descriptions now use first complete sentence instead of hard 200-character truncation — cleaner, more natural output for LLMs
- `llms-full.txt`: entries now use `### [Title](url)` headings, `> description` blockquotes, and `---` separators between articles, making article boundaries unambiguous for LLM parsers

## [0.1.0] - 2026-08-20

### Added
- Initial release
- `Jekyll::Generator` that builds `/llms.txt` automatically on each build
- Support for posts, named collections, and explicit page URLs per section
- Per-document opt-out via `llms_txt: false` frontmatter
- Optional `/llms-full.txt` with stripped-HTML content (config: `full: true`)
- Optional `<link rel="ai" href="/llms.txt">` injection into HTML `<head>`
- Limit control per section (`limit:`)
- Configuration with `title`, `tagline`, `intro`, and `sections`
