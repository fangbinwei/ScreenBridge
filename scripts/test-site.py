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
        for lang, other in [('en', 'zh-Hans'), ('zh-Hans', 'en')]:
            page = self.read(lang + '/index.html')
            self.assertNotIn('noindex', page)
            self.assertIn(f'rel="canonical" href="{BASE}{lang}/"', page)
            self.assertIn(f'hreflang="{other}" href="{BASE}{other}/"', page)
            self.assertIn(f'href="../{other}/"', page)
            schema = json.loads(page.split('application/ld+json">')[1].split('</script>')[0])
            self.assertEqual(schema['softwareVersion'], VERSION)
        self.assertIn(BASE + 'sitemap.xml', self.read('robots.txt'))
        urls = ElementTree.fromstring(self.read('sitemap.xml'))
        self.assertEqual([row[0].text for row in urls], [BASE + 'en/', BASE + 'zh-Hans/'])
        self.assertFalse(list(self.out.rglob('*.zip')))

    def test_only_the_universal_app_needs_a_release_asset(self):
        self.render('--repository', REPO, '--release', 'v' + VERSION, '--base-url', BASE)
        repo = f'https://github.com/{REPO}'
        app = f'{repo}/releases/download/v{VERSION}/ScreenBridge-{VERSION}-universal.zip'
        for path in self.out.rglob('*.html'):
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
        for lang in ('en', 'zh-Hans'):
            guide = self.read(lang + '/install.html')
            self.assertIn('<meta name="robots" content="noindex">', guide)
            self.assertIn('id="install-steps"', guide)
            self.assertIn('href="' + BASE + lang + '/"', guide)
            self.assertIn(f'ScreenBridge-{VERSION}-universal.zip" download', guide)
            self.assertNotIn('install', self.read('sitemap.xml'))
        for args in (release, ('--repository', REPO, '--base-url', BASE), ()):
            self.render(*args)
            self.assertFalse(list(self.out.rglob('install.html')))
            self.assertNotIn('history.pushState', self.read())

    @unittest.skipUnless(shutil.which('node'), 'Node.js needed for browser history tests')
    def test_download_keeps_the_native_link_and_guide_history(self):
        self.render('--repository', REPO, '--release', 'v' + VERSION, '--base-url', BASE)
        # Run the rendered handlers with a minimal DOM. No network or actual downloads.
        html = self.read('zh-Hans/index.html')
        handlers = html[html.index('const home='):html.index('const clamp =')]
        harness = """
        const assert = require('node:assert/strict');
        for (const direct of [false, true]) {
          const initial='/tools/zh-Hans/', target=initial+'install';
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
        subprocess.run(['node', '-e', harness], check=True)

    def test_invalid_inputs(self):
        for args in [('--repository', '../example'), ('--release', 'v'+VERSION),
                     ('--repository', REPO, '--release', 'v0.0'),
                     ('--downloads', '--repository', REPO), ('--base-url', 'http://example.org'),
                     ('--base-url', 'https://test@example.org/')]:
            self.render(*args, fails=True)


if __name__ == '__main__':
    unittest.main()
