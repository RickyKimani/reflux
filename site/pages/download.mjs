// Installing: a button for the reader's own system, then the repository's page.
import { document } from '../lib/text.mjs';
import { repository, version } from '../lib/source.mjs';
import { doc, found } from './docs.mjs';

const file = (name) => `${repository}/releases/download/v${version}/${name}`;

export default async function ({ add, site, search }) {
  const d = document('docs/install.md', {
    site,
    swaps: [
      [/VERSION/g, version],
      [
        /\[ui\.md\]\([^)]*\) has the application's\s+installers, and \[python\.md\]\([^)]*\) the Python package\./,
        'The [Python guide](python.md#installing) has more on the package.',
      ],
    ],
  });
  search.push(['Installing reflux', 'download/', 'Guide'], ...found(d.headings, 'download/', 'Installing'));
  const lead = `<div class="get">
<div data-os="windows"><h2 id="windows">Windows 10 and 11</h2><p><a class="button primary" href="${file(`reflux_${version}_x64-setup.exe`)}">Download the application</a></p><p>An installer. It’s not signed yet, so Windows asks before it runs: <b>More info</b>, then <b>Run anyway</b>. A PC with Smart App Control on may refuse it altogether.</p></div>
<div data-os="linux"><h2 id="linux">Linux</h2><p><a class="button primary" href="${file(`reflux_${version}_amd64.deb`)}">Download the .deb</a> <a class="button" href="${file(`reflux_${version}_amd64.AppImage`)}">The AppImage</a></p><p>The <code>.deb</code> is for Ubuntu and Debian. The AppImage runs on others without installing.</p></div>
<div><h2 id="python">Python, on either</h2><pre class="code" tabindex="0"><code>pip install reflux-sim</code></pre><p>Then <code>import reflux</code>. <a href="~/python/">The guide</a> starts from there.</p></div>
</div>
<p>These are version ${version}, for 64-bit processors. There’s no macOS version yet.</p>`;
  add({
    path: 'download/',
    nav: 'download/',
    kind: 'doc',
    title: 'Download',
    description: `Download reflux ${version} for Windows and Linux: the application, the command line, or the Python package.`,
    body: doc({ title: 'Download reflux', lead, html: d.html, headings: d.headings }),
  });
}
