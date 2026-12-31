/* Drive the browser bridge template in one Playwright process, with no game WASM. */
const { readFileSync, writeFileSync } = require('node:fs');
const { join } = require('node:path');
const { chromium } = require(process.env.KAPAI_PLAYWRIGHT_MODULE || 'playwright');

async function run() {
    const [sizeArg, matchId, movesPath, accountScriptPath, resultPath] = process.argv.slice(2);
    const size = Number(sizeArg);
    if (![2, 3, 4].includes(size) || !/^[0-9a-f-]{36}$/.test(matchId) ||
        !movesPath || !accountScriptPath || !resultPath) {
        throw new Error('Usage: node run_coop_browser.cjs <size> <match-uuid> <moves.jsonl> <accounts.js> <result.json>');
    }
    const moves = readFileSync(movesPath, 'utf8').trim().split('\n').map(JSON.parse);
    const accountScript = readFileSync(accountScriptPath, 'utf8');
    const template = readFileSync(join(__dirname, 'coop_browser.js'), 'utf8');
    const browser = await chromium.launch({
        executablePath: process.env.KAPAI_CHROMIUM_BIN || undefined,
        args: ['--disable-gpu', '--disable-dev-shm-usage', '--renderer-process-limit=4'],
    });
    try {
        const scenario = {size, matchId, moves, address: 1 + Math.floor(Math.random() * 253)};
        const test = new Function('__KAPAI_SCENARIO__', '__KAPAI_ACCOUNT_SCRIPT__', 'return (' + template + ');')(scenario, accountScript);
        const result = await test({context: () => ({browser: () => browser})});
        writeFileSync(resultPath, JSON.stringify(result, null, 2) + '\n');
        console.log(result);
        return result.passed ? 0 : 1;
    } finally {
        await browser.close();
    }
}
run().then(code => { process.exitCode = code; }).catch(error => { console.error(error); process.exitCode = 1; });
