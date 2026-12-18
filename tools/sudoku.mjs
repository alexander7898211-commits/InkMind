// Rebuild the offline Sudoku library with Node.js. No network or third-party data.
import { readFileSync, writeFileSync } from 'node:fs';

const file = new URL('../InkMind.swiftpm/Sources/Resources/Sudoku.txt', import.meta.url);
const all = 511;
const cells = Array.from({ length: 81 }, (_, i) => i);
const row = cells.map(i => Math.floor(i / 9));
const col = cells.map(i => 9 + i % 9);
const box = cells.map(i => 18 + Math.floor(i / 27) * 3 + Math.floor(i % 9 / 3));
const groups = Array.from({ length: 27 }, (_, g) => cells.filter(i =>
    row[i] === g || col[i] === g || box[i] === g));
const peers = cells.map(i => cells.filter(j => i !== j &&
    (row[i] === row[j] || col[i] === col[j] || box[i] === box[j])));
const bits = new Uint8Array(all + 1);
for (let mask = 1; mask <= all; mask++) bits[mask] = 1 + bits[mask & (mask - 1)];

// Use the same stream on every machine. Keep generation independent of time.
let seed = 0x065c2016;
function random(limit) {
    seed ^= seed << 13;
    seed ^= seed >>> 17;
    seed ^= seed << 5;
    return Math.floor((seed >>> 0) * limit / 4294967296);
}

function shuffle(items) {
    for (let i = items.length - 1; i > 0; i--) {
        const j = random(i + 1);
        [items[i], items[j]] = [items[j], items[i]];
    }
    return items;
}

// Entries are one-hot bits. The three masks covering a cell never contain
// duplicate digits, so toggling an entry undoes its assignment exactly.
const board = new Uint16Array(81);
const used = new Uint16Array(27);
function toggle(i, bit) {
    board[i] ^= bit;
    used[row[i]] ^= bit;
    used[col[i]] ^= bit;
    used[box[i]] ^= bit;
}

function candidates(i) {
    return all ^ (used[row[i]] | used[col[i]] | used[box[i]]);
}

// Build one random completion. On later calls count up to the supplied
// limit, restoring every cell on exit. Never use a search timeout as proof.
function search(limit, generate = false) {
    let best = 10, choices = 0, index = -1;
    for (let i = 0; i < 81; i++) {
        if (board[i]) continue;
        const mask = candidates(i);
        if (!mask) return 0;
        if (bits[mask] < best) {
            index = i;
            choices = mask;
            best = bits[mask];
            if (best === 1) break;
        }
    }
    if (index < 0) return 1;
    let count = 0;
    while (choices) {
        let selection = choices;
        if (generate && bits[selection] > 1) {
            for (let k = random(bits[selection]); k > 0; k--) selection &= selection - 1;
        }
        const bit = selection & -selection;
        toggle(index, bit);
        count += search(limit - count, generate);
        if (generate && count) return 1;
        toggle(index, bit);
        if (count >= limit) break;
        choices ^= bit;
    }
    return count;
}

function make(target) {
    board.fill(0);
    used.fill(0);
    if (!search(1, true)) throw new Error('Empty grid is unsolvable');
    let clues = 81;
    for (const i of shuffle(cells.slice())) {
        const original = board[i];
        toggle(i, original);
        // The pre-removal grid was unique. Any second completion must
        // change this exact digit. Check those alternatives first.
        let other = candidates(i) ^ original;
        while (other) {
            const digit = other & -other;
            toggle(i, digit);
            const found = search(1);
            toggle(i, digit);
            if (found) break;
            other ^= digit;
        }
        if (other) toggle(i, original);
        else if (--clues === target) break;
    }
    return Array.from(board, bit => bit ? 32 - Math.clz32(bit) : 0).join('');
}

function load(line) {
    if (!/^[0-9]{81}$/.test(line)) throw new Error('Invalid puzzle format');
    board.fill(0);
    used.fill(0);
    for (let i = 0; i < 81; i++) {
        const digit = Number(line[i]);
        if (!digit) continue;
        const bit = 1 << (digit - 1);
        if (!(candidates(i) & bit)) throw new Error('Conflicting clues');
        toggle(i, bit);
    }
}

// Pairs of intersecting units, for both pointing and claiming.
const intersections = [];
for (let a = 0; a < 27; a++) {
    for (let b = 0; b < 27; b++) {
        const shared = groups[a].filter(i => groups[b].includes(i));
        if (shared.length !== 3) continue;
        intersections.push({
            inside: shared,
            outside: groups[a].filter(i => !shared.includes(i)),
            other: groups[b].filter(i => !shared.includes(i))
        });
    }
}

function union(notes, unit) {
    let mask = 0;
    for (const i of unit) mask |= notes[i];
    return mask;
}

function remove(notes, unit, mask) {
    let changed = false;
    for (const i of unit) {
        if (notes[i] & mask) {
            notes[i] &= ~mask;
            changed = true;
        }
    }
    return changed;
}

function lock(notes) {
    for (const { inside, outside, other } of intersections) {
        const forced = union(notes, inside) & ~union(notes, outside);
        if (forced && remove(notes, other, forced)) return true;
    }
    return false;
}

function pair(notes) {
    for (const group of groups) {
        for (const i of group) {
            const mask = notes[i];
            if (bits[mask] !== 2) continue;
            for (const j of group) {
                if (j > i && notes[j] === mask &&
                    remove(notes, group.filter(k => k !== i && k !== j), mask)) return true;
            }
        }
    }
    return false;
}

function place(notes, i, bit) {
    notes[i] = 0;
    for (const j of peers[i]) notes[j] &= ~bit;
}

function hidden(notes) {
    for (const group of groups) {
        let once = 0, many = 0;
        for (const i of group) {
            many |= once & notes[i];
            once |= notes[i];
        }
        const unique = once & ~many;
        if (!unique) continue;
        for (const i of group) {
            if (notes[i] & unique) {
                place(notes, i, notes[i] & unique);
                return true;
            }
        }
    }
    return false;
}

// When the logical toolkit stalls, measure the remaining search tree.
// Explore every branch (including failed ones) so the score does not
// depend on trying the correct answer first.
function branches(notes, missing, depth, stats) {
    let index = -1, fewest = 10;
    for (let i = 0; i < 81; i++) {
        const n = bits[notes[i]];
        if (n && n < fewest) {
            fewest = n;
            index = i;
            if (n === 1) break;
        }
    }
    if (index < 0) return;
    let choices = notes[index];
    if (fewest > 1) {
        for (let g = 0; g < 27; g++) {
            let once = 0, many = 0;
            for (const i of groups[g]) {
                many |= once & notes[i];
                once |= notes[i];
            }
            if (once !== missing[g]) return;
            const forced = once & ~many;
            if (forced) {
                choices = forced & -forced;
                index = groups[g].find(i => notes[i] & choices);
                fewest = 1;
                break;
            }
        }
    }
    const next = depth + (fewest > 1 ? 1 : 0);
    stats.depth = Math.max(stats.depth, next);
    stats.forks += fewest - 1;
    for (let mask = choices; mask; mask &= mask - 1) {
        const bit = mask & -mask;
        stats.visits++;
        if (peers[index].some(j => notes[j] === bit)) continue;
        const child = fewest === 1 ? notes : notes.slice();
        const remaining = fewest === 1 ? missing : missing.slice();
        remaining[row[index]] ^= bit;
        remaining[col[index]] ^= bit;
        remaining[box[index]] ^= bit;
        place(child, index, bit);
        branches(child, remaining, next, stats);
    }
}

function rate(line) {
    load(line);
    const notes = Uint16Array.from(cells, i => board[i] ? 0 : candidates(i));
    const blanks = notes.reduce((n, m) => n + (m ? 1 : 0), 0);
    const stats = { line, blanks, waves: 0, hidden: 0, locks: 0, pairs: 0, depth: 0, forks: 0, visits: 0 };
    const singles = new Uint8Array(81);
    for (;;) {
        let count = 0;
        for (let i = 0; i < 81; i++) {
            if (bits[notes[i]] === 1) singles[count++] = i;
        }
        if (count) {
            stats.waves++;
            for (let j = 0; j < count; j++) place(notes, singles[j], notes[singles[j]]);
        } else if (hidden(notes)) stats.hidden++;
        else if (lock(notes)) stats.locks++;
        else if (pair(notes)) stats.pairs++;
        else break;
    }
    if (notes.some(Boolean)) branches(notes, Uint16Array.from(groups, g => union(notes, g)), 0, stats);
    return stats;
}

// A local scale, not a claim about the minimum technique possible. The
// same deterministic logical solver and search order are used for every grid.
function stars(s) {
    if (s.forks) return s.forks >= 10 && s.depth >= 4 ? 10 : 9;
    if (s.pairs) return 8;
    if (s.locks) return 7;
    if (s.hidden) return s.hidden >= 12 ? 6 : s.hidden >= 5 ? 5 : 4;
    const effort = s.blanks + 2 * s.waves;
    return effort > 60 ? 3 : effort > 44 ? 2 : 1;
}

const perLevel = 1000;
const levels = Array.from({ length: 10 }, (_, i) => i + 1);
function generate() {
    const lines = [];
    // Reject even different puzzles having exactly the same clue positions.
    const layouts = new Set();
    for (const level of levels) {
        let accepted = 0;
        const target = () => {
            if (level === 1) return 48 + random(7);
            if (level === 2) return 39 + random(7);
            if (level === 3) return 29 + random(9);
            if (level === 4) return 28 + random(8);
            if (level === 5 || level === 6) return 23 + random(8);
            return 22;
        };
        for (let attempt = 0; accepted < perLevel; attempt++) {
            if (attempt >= 150000) throw new Error('Insufficient puzzles at level ' + level);
            const line = make(target());
            const s = rate(line);
            if (stars(s) !== level) continue;
            if (level === 9 && (s.forks < 2 || s.forks >= 10)) continue;
            const layout = line.replace(/[1-9]/g, 'x');
            if (layouts.has(layout)) continue;
            layouts.add(layout);
            lines.push(line);
            accepted++;
        }
        console.log('Generated level', level);
    }
    return lines.join('\n') + '\n';
}

function verify(data) {
    const lines = data.trimEnd().split('\n');
    if (lines.length !== levels.length * perLevel || data !== lines.join('\n') + '\n') {
        throw new Error('Unexpected puzzle count or line endings');
    }
    const layouts = new Set();
    for (const level of levels) {
        const batch = lines.slice((level - 1) * perLevel, level * perLevel);
        const scores = batch.map(line => {
            const layout = line.replace(/[1-9]/g, 'x');
            if (layouts.has(layout)) throw new Error('Duplicate clue pattern');
            layouts.add(layout);
            load(line);
            if (search(2) !== 1) throw new Error('Missing or ambiguous solution');
            const s = rate(line);
            if (stars(s) !== level) throw new Error('Incorrect difficulty');
            return s;
        });
        const ranges = ['blanks', 'waves', 'hidden', 'locks', 'pairs', 'forks', 'depth'].map(key => {
            const values = scores.map(s => s[key]);
            return key + ' ' + Math.min(...values) + '..' + Math.max(...values);
        });
        console.log(level, ranges.join(', '));
    }
    console.log('Verified', layouts.size, 'unique layouts with exactly one solution each');
}

if (process.argv[2] === '--check') {
    verify(readFileSync(file, 'utf8').replaceAll('\r\n', '\n'));
} else if (process.argv.length === 2) {
    const data = generate();
    verify(data);
    writeFileSync(file, data);
} else {
    throw new Error('Usage: node tools/sudoku.mjs [--check]');
}
