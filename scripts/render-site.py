"""Generate both static sites. The preview works offline without a Git checkout."""
import argparse
import html
import json
import re
from pathlib import Path
from urllib.parse import urlsplit

SITE = Path(__file__).resolve().parents[1] / 'site'
LANGUAGES = {'en': 'English', 'zh-Hans': '简体中文'}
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


def render(template, lang, messages, root, base):
    other = next(code for code in LANGUAGES if code != lang)
    data = dict(messages, lang=lang, other=other, root=root, language=LANGUAGES[other])
    prefix = html.escape(base) if base else root
    suffix = '' if base else 'index.html'
    links = [f'<link rel="canonical" href="{prefix}{lang}/{suffix}">']
    for code in LANGUAGES:
        links.append(f'<link rel="alternate" hreflang="{code}" href="{prefix}{code}/{suffix}">')
    if not base:
        links.append('<meta name="robots" content="noindex">')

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


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--output', type=Path, default=Path('dist/preview'))
    parser.add_argument('--downloads', action='store_true', help='Link the two archives in the output folder')
    parser.add_argument('--base-url', default='', help='Public HTTPS site root including any path prefix')
    args = parser.parse_args()
    base = args.base_url
    if base:
        url = urlsplit(base)
        if url.scheme != 'https' or not url.netloc or url.query or url.fragment:
            parser.error('Expected an absolute HTTPS base URL without query or fragment')
        base = base.rstrip('/') + '/'
    template = (SITE / 'template.html').read_text(encoding='utf-8')
    required = {key for _, key in TOKEN.findall(template)} - {'lang', 'other', 'root', 'language', 'metadata'}
    catalogs = {lang: read_messages(lang, required | {'instructions'}) for lang in LANGUAGES}
    if args.downloads:
        for archive in ('ScreenBridge.zip', 'ScreenBridge-source.zip'):
            if not (args.output / archive).is_file():
                parser.error('Missing ' + archive)
    else:
        template = re.sub(r'^.*href="{{root}}ScreenBridge.*? download>.*\n', '', template, flags=re.M)
        template = template.replace('{{download}}', '{{instructions}}')
    # Keep the previous Chinese playground URL working alongside the default English page.
    for lang, page in [('en', 'index.html'), ('zh-Hans', 'playground.html')]:
        for root, path in [('', args.output / page), ('../', args.output / lang / 'index.html')]:
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(render(template, lang, catalogs[lang], root, base), encoding='utf-8')


if __name__ == '__main__':
    main()
