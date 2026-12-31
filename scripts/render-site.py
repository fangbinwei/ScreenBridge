"""Generate both static sites. The preview works offline without a Git checkout."""
import argparse
import html
import json
import os
import re
from pathlib import Path
from urllib.parse import urljoin, urlsplit

SITE = Path(__file__).resolve().parents[1] / 'site'
LANGUAGES = {'en': 'English', 'zh-Hans': '简体中文'}
HOME_PATHS = {'en': '', 'zh-Hans': 'zh-Hans/'}
TOKEN = re.compile(r'{{(js:)?(\w+)}}')
MARKUP = {'[br]': '<br>', '[mark]': '<mark>', '[/mark]': '</mark>',
          '{command}': '<code>bash scripts/build-app.sh</code>', '{folder}': '<code>dist</code>'}


def read_messages(lang, required):
    messages = json.loads((SITE / (lang + '.json')).read_text(encoding='utf-8'))
    if set(messages) != required:
        raise ValueError(f'{lang}: unexpected or missing keys {set(messages) ^ required}')
    for key, text in messages.items():
        if not text.strip() or text.count('[mark]') != text.count('[/mark]'):
            raise ValueError(f'{lang}: invalid {key}')
    for placeholder in ('{command}', '{folder}'):
        if messages['buildInstructions'].count(placeholder) != 1:
            raise ValueError(f'{lang}: missing or repeated {placeholder}')
    return messages


def render(template, lang, messages, root, base, repository, tag, downloads, version):
    other = next(code for code in LANGUAGES if code != lang)
    sections = {'app': bool(downloads or tag), 'repo': bool(repository), 'publicRelease': bool(base and tag),
                'release': bool(tag), 'sourceOnly': bool(repository and not tag)}
    def section(match):
        return match[2] if sections[match[1]] else ''
    template = re.sub(r'<!--if (\w+)-->(.*?)<!--end-->', section, template, flags=re.S)
    prefix = urlsplit(base).path
    homes = {code: base + HOME_PATHS[code] if base else f'{root}{code}/index.html' for code in LANGUAGES}
    data = dict(messages, lang=lang, other=other, root=root, language=LANGUAGES[other],
                languageUrl=prefix + HOME_PATHS[other] if base else homes[other],
                guidePath=f'{prefix}{lang}/install',
                version=version, repository=repository)
    if tag:
        data.update(appUrl=f'{repository}/releases/download/{tag}/ScreenBridge-{version}-universal.zip',
                    sourceUrl=f'{repository}/archive/refs/tags/{tag}.zip',
                    notesUrl=f'{repository}/releases/tag/{tag}')
    elif downloads:
        data.update(appUrl=root + 'ScreenBridge.zip', sourceUrl=root + 'ScreenBridge-source.zip')
    else:
        data['download'] = messages['instructions']
    canonical = html.escape(homes[lang])
    links = [f'<link rel="canonical" href="{canonical}">']
    for code, url in homes.items():
        links.append(f'<link rel="alternate" hreflang="{code}" href="{html.escape(url)}">')
    if not base:
        links.append('<meta name="robots" content="noindex">')
    else:
        links.extend(['<meta property="og:type" content="website">',
                      f'<meta property="og:url" content="{canonical}">',
                      f'<meta property="og:title" content="{html.escape(data["title"])}">',
                      f'<meta property="og:description" content="{html.escape(data["description"])}">'])
        # These public tags verify ownership of the deployed site only.
        for name, key in [('google-site-verification', 'GOOGLE_SITE_VERIFICATION'),
                          ('msvalidate.01', 'BING_SITE_VERIFICATION')]:
            value = os.environ.get(key, '').strip()
            if value:
                if not re.fullmatch(r'[A-Za-z0-9_=-]{1,256}', value):
                    raise ValueError(f'Expected the verification code only for {key}')
                links.append(f'<meta name="{name}" content="{value}">')
        product = {'@context': 'https://schema.org', '@type': 'SoftwareApplication',
                   'name': 'ScreenBridge', 'applicationCategory': 'UtilitiesApplication',
                   'operatingSystem': 'macOS 13+', 'inLanguage': lang, 'url': homes[lang],
                   'description': data['description']}
        if sections['app']:
            product.update(softwareVersion=version, downloadUrl=urljoin(homes[lang], data['appUrl']))
        schema = json.dumps(product, ensure_ascii=False).replace('<', r'\u003c')
        links.append(f'<script type="application/ld+json">{schema}</script>')

    def substitute(match):
        js, key = match.groups()
        if key == 'metadata':
            return '\n'.join(links)
        if js:
            return json.dumps(data[key], ensure_ascii=False).replace('<', r'\u003c')
        value = html.escape(data[key])
        if key in ('layoutTitle', 'cornerTitle', 'buildInstructions'):
            for token, markup in MARKUP.items():
                value = value.replace(token, markup)
        return value

    return TOKEN.sub(substitute, template)


def pages_routes(output, base):
    # Exact rules take precedence over static files on Pages. Keep the files
    # themselves so the site still works on hosts without Pages redirects.
    prefix = urlsplit(base).path
    aliases = {'': ('en', 'en/', 'en/index.html', 'index.html'),
               'zh-Hans/': ('playground', 'playground.html', 'playground/', 'zh-hans', 'zh-hans/')}
    rules = (f'{prefix}{alias} {prefix}{target} 301' for target, names in aliases.items() for alias in names)
    (output / '_redirects').write_text('\n'.join(rules) + '\n', encoding='utf-8')
    # Without a top-level 404, Pages serves the English homepage for unknown paths.
    missing = (SITE / '404.html').read_text(encoding='utf-8')
    (output / '404.html').write_text(missing.replace('{{root}}', html.escape(prefix)), encoding='utf-8')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--output', type=Path, default=Path('dist/preview'))
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument('--downloads', action='store_true', help='Link the two archives in the output folder')
    mode.add_argument('--repository', metavar='OWNER/REPO', help='Link to GitHub from a static host')
    parser.add_argument('--release', metavar='vX.Y.Z', help='Link to a published GitHub release')
    parser.add_argument('--base-url', default='', help='Public HTTPS site root including any path prefix')
    args = parser.parse_args()
    base = args.base_url
    if base:
        url = urlsplit(base)
        if (url.scheme != 'https' or not url.hostname or url.username is not None or url.query
                or url.fragment or any(c.isspace() for c in base) or '\\' in base):
            parser.error('Expected an absolute HTTPS base URL without credentials, query or fragment')
        base = base.rstrip('/') + '/'
        if any(token in urlsplit(base).path for token in ('//', '*', ':')):
            parser.error('Expected a static path prefix for Pages redirects')
    version = (SITE.parent / 'VERSION').read_text(encoding='utf-8').splitlines()[0]
    part = r'(?:0|[1-9][0-9]{0,8})'
    if not re.fullmatch(rf'{part}\.{part}\.{part}', version):
        parser.error('Invalid VERSION')
    repository = ''
    if args.repository:
        if not re.fullmatch(r'[A-Za-z0-9-]+/[A-Za-z0-9_-][A-Za-z0-9_.-]*', args.repository):
            parser.error('Expected a GitHub repository in OWNER/REPO format')
        repository = 'https://github.com/' + args.repository
    if args.release is not None and (not repository or args.release != 'v' + version):
        parser.error('--release requires --repository and the tag matching VERSION')
    template = (SITE / 'template.html').read_text(encoding='utf-8')
    generated = {'lang', 'other', 'root', 'language', 'metadata', 'languageUrl', 'guidePath', 'repository',
                 'version', 'sourceUrl', 'appUrl', 'notesUrl'}
    required = {key for _, key in TOKEN.findall(template)} - generated
    catalogs = {lang: read_messages(lang, required | {'instructions'}) for lang in LANGUAGES}
    if args.downloads:
        for archive in ('ScreenBridge.zip', 'ScreenBridge-source.zip'):
            if not (args.output / archive).is_file():
                parser.error('Missing ' + archive)
    for lang, page in [('en', 'index.html'), ('zh-Hans', 'playground.html')]:
        localized = args.output / lang / 'index.html'
        for root, path in [('', args.output / page), ('../', localized)]:
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(render(template, lang, catalogs[lang], root, base, repository,
                                   args.release, args.downloads, version), encoding='utf-8')
        # Pages serves install.html at /<language>/install. A direct visit or
        # reload opens the guide without requesting a second download.
        guide = args.output / lang / 'install.html'
        if base and args.release:
            content = localized.read_text(encoding='utf-8').replace(
                '<head>', '<head>\n<meta name="robots" content="noindex">', 1)
            guide.write_text(content, encoding='utf-8')
        else:
            guide.unlink(missing_ok=True)
    if base:
        pages_routes(args.output, base)
        paths = ''.join(f'<url><loc>{html.escape(base + path)}</loc></url>' for path in HOME_PATHS.values())
        (args.output / 'sitemap.xml').write_text(
            f'<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">{paths}</urlset>\n', encoding='utf-8')
        (args.output / 'robots.txt').write_text(f'User-agent: *\nAllow: /\nSitemap: {base}sitemap.xml\n', encoding='utf-8')
    else:
        for name in ('sitemap.xml', 'robots.txt', '_redirects', '404.html'):
            (args.output / name).unlink(missing_ok=True)
    # Keep the public IndexNow ownership file at the URL sent to the search engine.
    proof = args.output / 'verify-indexnow.txt'
    key = os.environ.get('INDEXNOW_KEY', '').strip()
    if base and key:
        if not re.fullmatch(r'[A-Za-z0-9-]{8,128}', key):
            parser.error('Invalid IndexNow verification key')
        proof.write_text(key, encoding='utf-8')
    else:
        proof.unlink(missing_ok=True)
    # Only a public release has a matching, downloadable GitHub tag. A source
    # preview in a reused directory must not keep advertising an old tag.
    feed = args.output / 'appcast.json'
    if base and args.release:
        feed.write_text(json.dumps({'version': version}) + '\n', encoding='utf-8')
    else:
        feed.unlink(missing_ok=True)


if __name__ == '__main__':
    main()
