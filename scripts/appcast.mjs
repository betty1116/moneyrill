// The feed the Mac app reads to find an update (Sparkle's appcast.xml), for one release: its version, where its DMG is, and
// the DMG's signature. release.yml runs it, and src/app/scripts/test-update.sh tries its output with Sparkle.
//   node scripts/appcast.mjs DMG VERSION BUILD URL [NOTES.md] <private-key >appcast.xml
// The private key comes on stdin, as Sparkle's `generate_keys -x` writes it; SPARKLE_PUBLIC_KEY is the one in the app. No
// packages: the job that holds the key runs nothing else.
import { Buffer } from 'node:buffer';
import console from 'node:console';
import { createPrivateKey, createPublicKey, sign, verify } from 'node:crypto';
import { readFileSync } from 'node:fs';
import process from 'node:process';

function fail(message) {
  console.error(message);
  process.exit(1);
}

const [dmg, version, build, url, notes] = process.argv.slice(2);
if (!url) fail('Usage: appcast.mjs DMG VERSION BUILD URL [NOTES.md] <private-key');
if (!/^\d+\.\d+\.\d+$/.test(version)) fail(`Not a version: ${version}`);
if (!/^\d+(\.\d+)*$/.test(build)) fail(`Not a build number: ${build}`);
if (/[<>&"\s]/.test(url)) fail(`Not a plain address: ${url}`);

const seed = Buffer.from(readFileSync(0, 'utf8').trim(), 'base64');
if (seed.length !== 32)
  fail('The private key on stdin is missing, or is not one from generate_keys -x.');
const appKey = Buffer.from(process.env.SPARKLE_PUBLIC_KEY ?? '', 'base64');
if (appKey.length !== 32) fail('SPARKLE_PUBLIC_KEY is not set.');

// Node reads a key in DER: these bytes say "Ed25519", and the 32 of the key follow.
const der = (prefix, key) => Buffer.concat([Buffer.from(prefix, 'hex'), key]);
const privateKey = createPrivateKey({
  key: der('302e020100300506032b657004220420', seed),
  format: 'der',
  type: 'pkcs8',
});
const publicKey = createPublicKey({
  key: der('302a300506032b6570032100', appKey),
  format: 'der',
  type: 'spki',
});

const file = readFileSync(dmg);
const signature = sign(null, file, privateKey);
// With another key every installed app would refuse the update: better to find out here.
if (!verify(null, file, publicKey, signature))
  fail('The private key does not belong to SPARKLE_PUBLIC_KEY.');

const text = notes ? readFileSync(notes, 'utf8').trim().replaceAll(']]>', ']]]]><![CDATA[>') : '';
console.log(`<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Moneyrill</title>
    <item>
      <title>${version}</title>
      <pubDate>${new Date().toUTCString()}</pubDate>
      <sparkle:version>${build}</sparkle:version>
      <sparkle:shortVersionString>${version}</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>26.0</sparkle:minimumSystemVersion>
      <sparkle:hardwareRequirements>arm64</sparkle:hardwareRequirements>${
        text && `\n      <description sparkle:format="markdown"><![CDATA[${text}]]></description>`
      }
      <enclosure url="${url}" length="${file.length}" type="application/octet-stream" sparkle:edSignature="${signature.toString('base64')}"/>
    </item>
  </channel>
</rss>`);
