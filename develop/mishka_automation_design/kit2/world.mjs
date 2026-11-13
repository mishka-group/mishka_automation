// Loads the whole sample world in node, for checks: node world.mjs "<js expression using D, sim, H>"
import fs from 'fs';
const base = fs.readFileSync(new URL('./data.js', import.meta.url), 'utf8');
const mods = fs.readdirSync(new URL('./data/', import.meta.url)).filter(f => f.endsWith('.js')).sort().map(f => fs.readFileSync(new URL('./data/' + f, import.meta.url), 'utf8')).join('\n');
const src = base.replace('/*%%MORE_DATA%%*/', () => mods) + '\nreturn makeData();';
const D = new Function(src)();
const H = { T: 20, num: n => Math.round(n).toLocaleString('en-US'), ago: s => s < 60 ? Math.round(s) + ' s ago' : Math.round(s / 60) + ' min ago', dur: s => s + ' s', left: s => Math.round(s / 60) + ' min', money: (n, d) => '$' + Number(n).toFixed(d || 2), av: n => ({ i: n.split(' ').map(x => x[0]).join('').slice(0, 2), bg: '#eee', fg: '#333' }), G: 'g', A: 'a', R: 'r', N: 'n', I: 'i', S: {}, forms: {} };
const S = {}; const sim = D.sim(20, S);
const out = new Function('D', 'sim', 'H', 'S', 'return (' + process.argv[2] + ')')(D, sim, H, S);
console.log(typeof out === 'string' ? out : JSON.stringify(out, null, 1));
