# jekyll-llms-generator

A Jekyll plugin that builds `/llms.txt` (and optionally `/llms-full.txt`) every time your site builds.

[![Gem Version](https://badge.fury.io/rb/jekyll-llms-generator.svg)](https://badge.fury.io/rb/jekyll-llms-generator)

## What is llms.txt?

[llms.txt](https://llmstxt.org/) is a convention for giving AI models a plain-text map of your site. It works a bit like `robots.txt`, but it lists what matters and where to find it.

## Installation

Add to your site's `Gemfile`:

```ruby
gem "jekyll-llms-generator", "~> 0.4"
```

Add to your `_config.yml` plugins list:

```yaml
plugins:
  - jekyll-llms-generator
```

Then run `bundle install`.

## Configuration

The plugin is opt-in. Without an `llms_txt:` key in `_config.yml` it writes no files and adds no tags. Add the key (an empty `llms_txt: {}` is enough) to turn it on, and set `enabled: false` to switch it off again.

```yaml
llms_txt:
  title: "Jason Chance"
  tagline: "Downtown revitalization, local government technology, and public finance."
  intro: |
    Jason Chance is a DDA director and web developer writing about public finance,
    local government technology, and downtown revitalization.
  link_tag: true       # add <link rel="describedby" href="/llms.txt"> to every HTML page (default: true)
  full: false          # also write /llms-full.txt with the full text of each entry (default: false)
  sections:
    - title: "Blog Posts"
      collection: posts
      limit: 20          # optional: cap number of items
    - title: "Projects"
      collection: projects
    - title: "Pages"
      pages:
        - /about/
        - /contact/
```

### Options

| Key | Default | Description |
|-----|---------|-------------|
| `enabled` | `true` | Set to `false` to turn the plugin off while keeping the block |
| `title` | site `title` | H1 heading at the top of `llms.txt` |
| `tagline` | site `description` | Blockquote line below the title |
| `intro` | _(none)_ | Optional paragraph after the tagline |
| `link_tag` | `true` | Add `<link rel="describedby" href="/llms.txt">` to the `<head>` of every rendered HTML page. Set to `false` to skip it |
| `full` | `false` | Also write `/llms-full.txt` and link to it from `llms.txt` |
| `sections` | `[]` | Array of section definitions (see below) |

### Section options

Each section needs a `title`. Give it a `collection`, `pages`, or both.

| Key | Description |
|-----|-------------|
| `collection` | Jekyll collection name (`posts`, `projects`, etc.) |
| `limit` | Max number of items from this collection |
| `pages` | Array of URLs. They can match a page or a document in any collection, with or without the trailing slash (`/about` and `/about/` are the same) |

### What gets left out

A document or page is skipped when any of these is true:

- its front matter has `llms_txt: false`
- its front matter has `sitemap: false`
- its `robots` value contains `noindex`
- it belongs to a collection with `output: false` (those URLs don't exist on the built site)

### Titles and descriptions

A title with square brackets is escaped so the Markdown link stays intact. If an entry has no title, the plugin builds one from its slug or URL ("my-first-post" becomes "My First Post").

The description comes from the first of these that exists:

1. `description:` front matter
2. `tagline:` front matter
3. The first paragraph of the excerpt, cut to its first complete sentence

The excerpt is read as plain text, with Liquid tags removed and Markdown stripped. It is never rendered, so a broken tag in an excerpt can't stop the build.

## Output

**`/llms.txt`** is the compact index: title, tagline, intro, and a bulleted list of links with a one-sentence description for each section. When `full: true`, the header also links to `llms-full.txt`.

**`/llms-full.txt`** (when `full: true`) holds the full text of every listed entry. Each one has a `### [Title](url)` heading, a `> description` blockquote, the body, and a `---` separator.

The body is the page's own content after Jekyll has run Liquid on it (`{% include %}`, `{% cite %}` and `{{ }}` are resolved), before Markdown conversion and before your layout, so navigation and footers stay out. The plugin doesn't run Liquid itself. A small pass-through converter records what Jekyll's single Liquid render produced, so stateful tags (numbered citations, counters, once-per-page scripts) behave exactly as they do without the plugin. The result is plain Markdown:

- headings stay as `##` lines, with paragraphs and lists separated by blank lines
- fenced code blocks (and `{% highlight %}` blocks) come out as fenced blocks
- links are `[text](absolute-url)`, with relative links resolved against your `url` and `baseurl`
- HTML tags are removed and entities are decoded

If nothing was captured for an entry (for example a `.txt` page, which Jekyll doesn't convert), the plugin logs a warning and leaves that entry's body out. A Liquid error in a page fails the build the way it does without the plugin.

## Discovery

The llmstxt.org spec says a page can point to the `llms.txt` that covers it with `rel="describedby"`, as an HTML `<link>` or an HTTP `Link:` header. With `link_tag: true` the plugin adds the `<link>` to the final HTML of every page and document, layout-based or not, with the href following your `baseurl`. If you'd rather send the HTTP header from your server or CDN, set `link_tag: false`.

Crawlers also check `<your-site>/llms.txt` directly, and the header link in `llms.txt` points them to `llms-full.txt`.

## Compatibility

- Jekyll 4.2 to 4.x (the capture uses the `post_convert` hook)
- Ruby 3.0 or newer (CI runs 3.1, 3.2 and 3.3)
- GitHub Pages works through the `remote_theme` workflow (list the plugin in `plugins:`)

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md).

## License

[MIT](LICENSE.txt) © Jason Chance
