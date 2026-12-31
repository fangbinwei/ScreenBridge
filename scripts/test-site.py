"""Exercise the bilingual renderer without network access or a macOS build."""
import json
import os
import shutil
from unittest.mock import patch
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from xml.etree import ElementTree

ROOT = Path(__file__).resolve().parents[1]
VERSION = (ROOT / 'VERSION').read_text().splitlines()[0]
BASE = 'https://example.org/tools/'
REPO = 'example/ScreenBridge'


class WebsiteTests(unittest.TestCase):
    def setUp(self):
        work = tempfile.TemporaryDirectory()
        self.addCleanup(work.cleanup)
        self.out = Path(work.name)

    def render(self, *args, fails=False):
        command = [sys.executable, str(ROOT / 'scripts/render-site.py'), '--output', str(self.out), *args]
        result = subprocess.run(command, capture_output=True, text=True)
        self.assertEqual(result.returncode != 0, fails, result.stderr)
        if fails:
            return
        for name, lang in [('index.html', 'en'), ('en/index.html', 'en'),
                           ('playground.html', 'zh-Hans'), ('zh-Hans/index.html', 'zh-Hans')]:
            page = (self.out / name).read_text(encoding='utf-8')
            self.assertIn(f'<html lang="{lang}">', page)
            self.assertNotIn('{{', page)
            self.assertNotIn('<!--if ', page)
            self.assertEqual(page.count('aria-haspopup="dialog" aria-controls="get"'), 2)
            self.assertLess(page.index('<main>'), page.index('<h1>'))
            self.assertLess(page.index('</main>'), page.index('<footer'))

    def read(self, name='index.html'):
        return (self.out / name).read_text(encoding='utf-8')

    def test_preview(self):
        self.render()
        self.assertIn('noindex', self.read())
        self.assertNotIn('.zip"', self.read())
        self.assertIn('href="../en/index.html"', self.read('zh-Hans/index.html'))

    def test_local_packages(self):
        self.render('--downloads', fails=True)
        for name in ('ScreenBridge.zip', 'ScreenBridge-source.zip'):
            (self.out / name).touch()
        self.render('--downloads')
        self.assertIn('href="ScreenBridge.zip"', self.read())
        self.assertIn('href="../ScreenBridge-source.zip"', self.read('en/index.html'))

    def test_verification_tags_are_for_public_pages_only(self):
        with patch.dict(os.environ, GOOGLE_SITE_VERIFICATION='example-code', BING_SITE_VERIFICATION='B123'):
            self.render('--base-url', BASE, '--repository', REPO)
            self.assertIn('<meta name="google-site-verification" content="example-code">', self.read())
            self.assertIn('<meta name="msvalidate.01" content="B123">', self.read('zh-Hans/index.html'))
            self.render()
            self.assertNotIn('google-site-verification', self.read())
            self.assertNotIn('msvalidate.01', self.read())
        with patch.dict(os.environ, GOOGLE_SITE_VERIFICATION='"><script>'):
            self.render('--base-url', BASE, '--repository', REPO, fails=True)

    def test_indexnow_proof_stays_on_the_public_site(self):
        with patch.dict(os.environ, INDEXNOW_KEY='test-public-verification'):
            for extra in [[], ['--release', 'v' + VERSION]]:
                self.render('--base-url', BASE, '--repository', REPO, *extra)
                self.assertEqual(self.read('verify-indexnow.txt'), 'test-public-verification')
            self.render()
            self.assertFalse((self.out / 'verify-indexnow.txt').exists())
        with patch.dict(os.environ, INDEXNOW_KEY='bad/verification'):
            self.render('--base-url', BASE, '--repository', REPO, fails=True)

    def test_source_only(self):
        self.render('--repository', REPO, '--base-url', BASE)
        self.assertIn('href="https://github.com/example/ScreenBridge"', self.read())
        self.assertNotIn('releases/download', self.read())
        self.assertNotIn('downloadUrl', self.read())

    def test_pages(self):
        self.render('--repository', REPO, '--release', 'v' + VERSION, '--base-url', BASE)
        for path, other in [('', 'zh-Hans/'), ('zh-Hans/', '')]:
            page = self.read(path + 'index.html')
            self.assertNotIn('noindex', page)
            self.assertIn(f'rel="canonical" href="{BASE}{path}"', page)
            self.assertIn(f'property="og:url" content="{BASE}{path}"', page)
            self.assertIn(f'rel="alternate" hreflang="en" href="{BASE}"', page)
            self.assertIn(f'rel="alternate" hreflang="zh-Hans" href="{BASE}zh-Hans/"', page)
            self.assertIn(f'href="/tools/{other}"', page)
            schema = json.loads(page.split('application/ld+json">')[1].split('</script>')[0])
            self.assertEqual(schema['url'], BASE + path)
            self.assertEqual(schema['softwareVersion'], VERSION)
        self.assertIn(BASE + 'sitemap.xml', self.read('robots.txt'))
        urls = ElementTree.fromstring(self.read('sitemap.xml'))
        self.assertEqual([row[0].text for row in urls], [BASE, BASE + 'zh-Hans/'])
        self.assertFalse(list(self.out.rglob('*.zip')))

    def test_pages_consolidates_aliases_and_returns_a_real_404(self):
        for prefix in ('/', '/tools/'):
            base = 'https://example.org' + prefix
            with patch.dict(os.environ, GOOGLE_SITE_VERIFICATION='test-code', INDEXNOW_KEY='example-proof'):
                self.render('--repository', REPO, '--base-url', base, '--release', 'v' + VERSION)
            # Only these exact paths may redirect. Feeds and ownership files stay at the root.
            routes = [line.split() for line in self.read('_redirects').splitlines()]
            aliases = {'en': '', 'en/': '', 'en/index.html': '', 'index.html': '',
                       'playground': 'zh-Hans/',
                       'playground.html': 'zh-Hans/', 'playground/': 'zh-Hans/',
                       'zh-hans': 'zh-Hans/', 'zh-hans/': 'zh-Hans/'}
            self.assertCountEqual(routes, [[prefix + src, prefix + dst, '301'] for src, dst in aliases.items()])
            missing = self.read('404.html')
            self.assertIn('name="robots" content="noindex"', missing)
            self.assertNotIn('rel="canonical"', missing)
            self.assertNotIn('download', missing)
            for target in set(aliases.values()):
                self.assertIn(f'href="{prefix}{target}"', missing)
                page = self.read(target + 'index.html')
                self.assertIn(f'rel="canonical" href="{base}{target}"', page)
                self.assertIn('name="google-site-verification" content="test-code"', page)
            self.assertEqual(self.read('verify-indexnow.txt'), 'example-proof')
        self.render()
        for name in ('_redirects', '404.html'):
            self.assertFalse((self.out / name).exists())

    def test_only_the_universal_app_needs_a_release_asset(self):
        self.render('--repository', REPO, '--release', 'v' + VERSION, '--base-url', BASE)
        repo = f'https://github.com/{REPO}'
        app = f'{repo}/releases/download/v{VERSION}/ScreenBridge-{VERSION}-universal.zip'
        for path in self.out.rglob('*.html'):
            if path == self.out / '404.html':
                continue
            with self.subTest(page=path.relative_to(self.out)):
                page = path.read_text(encoding='utf-8')
                self.assertEqual(page.count('href="' + repo + '/releases/download/'), 1)
                self.assertIn(f'<a class="btn" href="{app}" download>', page)
                self.assertIn(f'href="{repo}/releases/tag/v{VERSION}"', page)
                schema = json.loads(page.split('application/ld+json">')[1].split('</script>')[0])
                self.assertEqual(schema['downloadUrl'], app)
                source = page.split('<details id="build">')[1].split('</details>')[0]
                self.assertIn(f'href="{repo}/archive/refs/tags/v{VERSION}.zip"', source)
                self.assertNotIn('SHA256SUMS', page)
                self.assertNotIn('-source.zip', page)

    def test_update_feed_only_for_public_releases(self):
        feed = self.out / 'appcast.json'
        release = ('--repository', REPO, '--release', 'v' + VERSION)
        self.render(*release, '--base-url', BASE)
        self.assertEqual(json.loads(self.read('appcast.json')), {'version': VERSION})
        for args in (('--repository', REPO, '--base-url', BASE), release, (), ('--downloads',)):
            feed.write_text('stale')
            for name in ('ScreenBridge.zip', 'ScreenBridge-source.zip'):
                (self.out / name).touch()
            self.render(*args)
            self.assertFalse(feed.exists(), args)

    def test_install_guides_are_only_on_the_live_release(self):
        release = ('--repository', REPO, '--release', 'v' + VERSION)
        self.render(*release, '--base-url', BASE)
        for lang, home in [('en', BASE), ('zh-Hans', BASE + 'zh-Hans/')]:
            guide = self.read(lang + '/install.html')
            self.assertIn('<meta name="robots" content="noindex">', guide)
            self.assertIn('id="install-steps"', guide)
            self.assertIn(f'rel="canonical" href="{home}"', guide)
            self.assertIn(f'ScreenBridge-{VERSION}-universal.zip" download', guide)
            self.assertNotIn('install', self.read('sitemap.xml'))
        for args in (release, ('--repository', REPO, '--base-url', BASE), ()):
            self.render(*args)
            self.assertFalse(list(self.out.rglob('install.html')))
            self.assertNotIn('history.pushState', self.read())

    @unittest.skipUnless(shutil.which('node'), 'Node.js needed for browser history tests')
    def test_download_keeps_the_native_link_and_guide_history(self):
        self.render('--repository', REPO, '--release', 'v' + VERSION, '--base-url', BASE)
        for path, lang in [('', 'en'), ('zh-Hans/', 'zh-Hans')]:
            with self.subTest(lang=lang):
                self.check_guide_history(self.read(path + 'index.html'), '/tools/' + path, f'/tools/{lang}/install')

    def check_guide_history(self, html, initial, target):
        # Run the rendered handlers with a minimal DOM. No network or actual downloads.
        handlers = html[html.index('const home='):html.index('const clamp =')]
        harness = """
        const assert = require('node:assert/strict');
        for (const direct of [false, true]) {
          const [initial, target] = process.argv.slice(1);
          const location={pathname: direct ? target : initial};
          const elements={}, on={}, install={
            open: !direct,
            querySelector: s=>{assert.equal(s,'a.btn[download]'); return {addEventListener:(k,f)=>on[k]=f}},
            showModal:()=>{install.open=true}, close:()=>{install.open=false; on.close()},
            addEventListener:(k,f)=>on[k]=f
          };
          const $=s=>s.includes('canonical') ? {href:'https://example.org'+initial} : (elements[s]??={});
          const addEventListener=(k,f)=>on[k]=f;
          let pushes=0;
          const history={
            pushState(state,_,path){pushes++; this.state=state; location.pathname=path},
            replaceState(state,_,path){this.state=state; location.pathname=path},
            back(){this.state=null; location.pathname=initial; on.popstate()}
          };
        """ + handlers + """
          if(!direct){
            on.click({button:0,metaKey:true});
            assert.equal(location.pathname,initial);
            on.click({button:0}); on.click({button:0});
          }
          assert.equal(pushes,direct?0:1);
          assert.equal(install.open,true);
          assert.equal(location.pathname,target);
          assert.equal(elements['#install-steps'].hidden,false);
          install.close();
          assert.equal(location.pathname,initial);
          assert.equal(elements['#install-steps'].hidden,true);
          location.pathname=target; on.popstate();
          assert.equal(install.open,true);
          history.back(); assert.equal(install.open,false);
        }
        """
        subprocess.run(['node', '-e', harness, initial, target], check=True)

    def test_invalid_inputs(self):
        for args in [('--repository', '../example'), ('--release', 'v'+VERSION),
                     ('--repository', REPO, '--release', 'v0.0'),
                     ('--downloads', '--repository', REPO), ('--base-url', 'http://example.org'),
                     ('--base-url', 'https://test@example.org/'), ('--base-url', 'https://example.org/*/'),
                     ('--base-url', 'https://example.org/:path/'), ('--base-url', 'https://example.org//other/')]:
            self.render(*args, fails=True)


if __name__ == '__main__':
    unittest.main()
