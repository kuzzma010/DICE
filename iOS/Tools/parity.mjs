import { readFileSync } from 'node:fs';
import { runInNewContext } from 'node:vm';

// Load only definitions from the original Mini App. Do not initialize Telegram,
// localStorage or Supabase. Fail if the expected entry points change.
const source = readFileSync(new URL('../../script.js', import.meta.url), 'utf8');
function section(from, until) {
  const a = source.indexOf(from);
  const b = source.indexOf(until, a + 1);
  if (a < 0 || b < 0) throw Error('Cannot extract ' + from);
  return source.slice(a, b);
}
const api = runInNewContext([
  section('const categories =', 'const versionScreen ='),
  section('const diceState =', 'initTelegram();'),
  section('function analyzeDice(', 'function showDiceWritePanel('),
  section('function isUpperDiceCategory(', 'function getDiceCategoryOptionLabel('),
  section('function getScoreValue(', 'function openNameModal('),
  '({ state, diceState, scoringIds, calculateDiceCategoryScore, analyzeDice, getUpperSum, getGrandTotal })'
].join('\n'));

const { state, diceState, scoringIds, calculateDiceCategoryScore, analyzeDice, getUpperSum, getGrandTotal } = api;
const labels = ['пара', 'две пары', 'сет', 'малый стрит', 'большой стрит', 'фулл-хаус', 'каре', 'покер', 'мусор'];
const output = Buffer.alloc(7776 * 32 * (1 + scoringIds.length * 3 + 8));
let offset = 0;
diceState.rollCount = 3;
for (let hand = 0; hand < 7776; hand++) {
  diceState.values = Array.from({ length: 5 }, (_, i) => Math.floor(hand / (6 ** i)) % 6 + 1);
  const combo = labels.indexOf(analyzeDice(diceState.values).combo);
  for (let mask = 0; mask < 32; mask++) {
    output[offset++] = combo;
    diceState.firstRollFlags = diceState.values.map((_, i) => Boolean(mask & (1 << i)));
    state.scores = { 0: {} };
    for (const id of scoringIds) {
      const { base, final, hasDouble, isUnavailable } = calculateDiceCategoryScore(id);
      if (!isUnavailable) state.scores[0][id] = String(final);
      output.writeInt8(base, offset++);
      output.writeInt8(final, offset++);
      output[offset++] = isUnavailable ? 2 : Number(hasDouble);
    }
    for (const version of ['kuzma', 'koro']) {
      state.version = version;
      output.writeInt16LE(getUpperSum(0), offset);
      output.writeInt16LE(getGrandTotal(0), offset + 2);
      offset += 4;
    }
  }
}
process.stdout.write(output);
