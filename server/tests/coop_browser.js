// Playwright CLI run-code template. Only the game-engine callback is simulated.
// Register, create/invite/join, bridge, TLS, WSS and results are the real paths.
async (page) => {
    const scenario = __KAPAI_SCENARIO__;
    const accountScript = __KAPAI_ACCOUNT_SCRIPT__;
    const origin = 'https://127.0.0.1:18546';
    const roles = ['P01', 'P04', 'P03', 'P02'];
    const start = Date.now();
    const contexts = [];
    const pages = [];
    const errors = [];
    const reconnects = [];
    const phases = {};
    const offerPhases = {relic: new Set(), grand: new Set()};
    const previewedSeats = new Set();
    const results = [];
    let room = '';
    let steps = 0;
    let revision = 0;
    let currentMove;
    const paths = [0, 0, 0, 0];
    const seatRevisions = Array(scenario.size).fill(0);
    const browser = page.context().browser();

    function assert(value, message) {
        if (!value) throw new Error(typeof message === 'string' ? message : JSON.stringify(message));
    }

    async function open(tab, operation, value) {
        await tab.evaluate(({operation, value}) => kapaiAccounts.openCoop(operation, value), {operation, value});
        await tab.waitForFunction(() => globalThis.coop.state || globalThis.coop.error, null, {polling: 30, timeout: 15000});
        const state = await tab.evaluate(() => {
            if (globalThis.coop.error) throw new Error(JSON.stringify(globalThis.coop.error));
            return globalThis.coop.state;
        });
        assert(state.type === 'room_snapshot', state.type);
        return state;
    }

    async function observe(tab, revision) {
        return await tab.evaluate((revision) => globalThis.coop.wait(() => {
            const state = globalThis.coop.state;
            return state && state.revision >= revision ? state : false;
        }), revision);
    }

    async function command(tab, action, payload, phase, preview = false, envelope = null) {
        const receipt = await tab.evaluate(async ({action, payload, phase, revision, preview, envelope}) => {
            const client = globalThis.coop;
            const state = envelope || await client.wait(() => client.state?.revision >= revision ? client.state : false);
            if (phase && state.phase_id !== phase) throw new Error(`Expected ${phase}, received ${state.phase_id}`);
            if (preview) {
                const requestId = crypto.randomUUID();
                client.preview = null;
                if (!kapaiAccounts.sendCoop(JSON.stringify({type: 'battle.preview', request_id: requestId, payload}))) {
                    throw new Error('Cannot send battle preview');
                }
                const result = await client.wait(() => client.preview?.request_id === requestId && client.preview);
                if (!result.accepted || !result.preview?.can_submit) throw new Error(JSON.stringify(result));
                payload = {...payload, preview_id: result.preview.preview_id};
            }
            client.receipt = null;
            if (!kapaiAccounts.sendCoop(JSON.stringify({
                type: 'command', protocol_version: 1, room_id: state.room_id,
                match_id: state.match_id, phase_id: state.phase_id,
                expected_revision: state.revision, expected_seat_revision: state.seat_revision,
                action, payload,
            }))) throw new Error('Bridge could not send command');
            return await client.wait(() => client.receipt);
        }, {action, payload, phase, revision, preview, envelope});
        assert(receipt.accepted && typeof receipt.command_id === 'string', {action, receipt});
        assert(envelope ? receipt.revision === revision + 1 : receipt.revision >= revision, 'unexpected committed revision');
        revision = receipt.revision;
        return receipt;
    }

    try {
        for (let i = 0; i < scenario.size; ++i) {
            const context = await browser.newContext({
                ignoreHTTPSErrors: true, viewport: i % 2 ? {width: 844, height: 390} : {width: 1280, height: 800},
                hasTouch: i % 2 === 1, isMobile: i % 2 === 1,
                extraHTTPHeaders: {'X-Forwarded-For': `198.19.${scenario.address}.${scenario.size * 8 + i}`},
            });
            contexts.push(context);
            const tab = await context.newPage();
            pages.push(tab);
            tab.on('pageerror', error => errors.push(error.message));
            // Provide only a blank engine surface in memory. Production accounts.js is unmodified.
            await tab.route(origin + '/__acceptance_engine_callback__', route => route.fulfill({body: '', contentType: 'text/html'}));
            await tab.goto(origin + '/__acceptance_engine_callback__');
            const signup = await tab.evaluate(async (i) => {
                const response = await fetch('/api/v1/auth/register', {
                    method: 'POST', headers: {'Content-Type': 'application/json'},
                    body: JSON.stringify({username: 'sim_' + i + '_' + crypto.randomUUID().slice(0, 8), password: 'isolated-browser-only'}),
                });
                return {status: response.status, user: await response.json()};
            }, i);
            assert(signup.status === 201 && signup.user.role === 'player', signup);
            await tab.addScriptTag({content: accountScript});
            await tab.evaluate(() => {
                const client = globalThis.coop = {state: null, error: null, waiting: new Set(), menu: null};
                client.wait = (read) => new Promise((resolve, reject) => {
                    let interval;
                    const check = () => {
                        const value = read();
                        if (value || client.error) {
                            clearTimeout(interval);
                            client.waiting.delete(check);
                            if (client.error) reject(new Error(JSON.stringify(client.error)));
                            else resolve(value);
                        }
                    };
                    client.waiting.add(check);
                    interval = setTimeout(() => {
                        client.waiting.delete(check);
                        reject(new Error(JSON.stringify({error: 'browser bridge timeout',
                            phase: client.state?.phase_id, revision: client.state?.revision})));
                    }, 60000);
                    check();
                });
                kapaiAccounts.connectGame((type, ...args) => {
                    if (type === 'switch') kapaiAccounts.reply(true);
                    if (type === 'account_menu') client.menu = args[0];
                    if (type !== 'coop') return;
                    const {type: kind, data} = JSON.parse(args[0]);
                    if (kind === 'opening') client.opening = data;
                    if (kind === 'room_snapshot' || kind === 'room_update') client.state = data;
                    if (kind === 'receipt') client.receipt = data;
                    if (kind === 'battle.preview') client.preview = data;
                    if (kind === 'reconnecting') client.state = null;
                    if (kind === 'error' || kind === 'lobby_error' || kind === 'room_exit') client.error = {kind, data};
                    [...client.waiting].forEach(check => check());
                });
            });
            await tab.waitForFunction(() => globalThis.coop.menu === 'ready', null, {timeout: 15000});
        }
        const host = await open(pages[0], 'create', JSON.stringify({room_name: `验收模拟${scenario.size}人`}));
        room = host.room_id;
        const invite = await pages[0].evaluate(() => globalThis.coop.opening.invite_code);
        assert(invite, 'no invitation');
        for (let i = 1; i < pages.length; ++i) {
            const joined = await open(pages[i], 'join', invite);
            assert(joined.room_id === room && joined.seat_no === i + 1, joined);
            revision = joined.revision;
        }
        for (let i = 0; i < pages.length; ++i) {
            await command(pages[i], 'lobby.set_character', {character_id: roles[i]}, null);
            await command(pages[i], 'lobby.set_ready', {ready: true}, null);
        }
        await command(pages[0], 'lobby.start', {}, null);
        assert((await observe(pages[0], revision)).match_id === scenario.matchId, 'wrong match allocation');

        for (const move of scenario.moves) {
            currentMove = move;
            const tab = pages[move.seat - 1];
            if (move.year > 1 && move.phase.startsWith('route_vote:') && !reconnects.some(row => row.year === move.year)) {
                const index = pages.length - 1;
                const reconnect = pages[index];
                const before = await observe(reconnect, revision);
                await reconnect.evaluate(() => { kapaiAccounts.closeCoop(); globalThis.coop.state = null; });
                const after = await open(reconnect, 'open', room);
                assert(before.phase_id === after.phase_id && before.match_id === after.match_id &&
                    before.seat_no === after.seat_no && JSON.stringify(before.node_path) === JSON.stringify(after.node_path),
                'reconnect changed route, phase, or seat');
                assert(after.seat_revision === seatRevisions[index], 'reconnect changed the seat action count');
                revision = after.revision;
                reconnects.push({year: move.year, seat: after.seat_no, phase: after.phase_id, revision});
            }
            const preview = move.action === 'battle.action' && move.payload.type === 'play_card' && !previewedSeats.has(move.seat);
            // Simulated engine can advance the envelope from committed receipts.
            // Verify actual transported state at every map departure and final result.
            const envelope = {room_id: room, match_id: scenario.matchId, phase_id: move.phase, revision,
                seat_revision: seatRevisions[move.seat - 1]};
            await command(tab, move.action, move.payload, move.phase, preview, envelope);
            if (move.phase === move.next_phase) seatRevisions[move.seat - 1]++;
            else seatRevisions.fill(0);
            if (preview) previewedSeats.add(move.seat);
            steps++;
            phases[move.action] = (phases[move.action] ?? 0) + 1;
            if (move.next_phase !== move.phase && move.action === 'route.vote') {
                const arrived = await observe(pages[0], revision);
                assert(arrived.phase_id === move.next_phase && arrived.current_node_id === move.payload.node_id, {
                    expected: move.next_phase, actual: arrived.phase_id, node: arrived.current_node_id,
                });
                paths[move.year - 1]++;
            }
            if (Object.hasOwn(offerPhases, move.offer)) offerPhases[move.offer].add(move.phase);
        }
        assert(JSON.stringify(paths) === '[12,12,14,14]', paths);
        assert(offerPhases.relic.size === 8 && offerPhases.grand.size === 4, 'missing scheduled reward');
        assert(reconnects.length === 3, reconnects);
        for (let i = 0; i < pages.length; ++i) {
            const done = await observe(pages[i], revision);
            assert(done.phase === 'settled' && done.personal.outcome === 'won' && done.result_route.length === 52, {
                phase: done.phase, outcome: done.personal.outcome, routeLength: done.result_route.length,
            });
            const history = await pages[i].evaluate(async (id) => {
                const response = await fetch('/api/v1/me/coop/matches/' + id);
                return {status: response.status, record: await response.json()};
            }, done.match_id);
            const record = history.record;
            assert(history.status === 200 && record.status === 'finished' && record.result.result === 'won' &&
                record.result.term === 4 && record.seat_no === i + 1 && record.detail.node_path.length === 52,
            {status: history.status, record: record.result});
            results.push({seat: record.seat_no, character: record.character_id, ending: record.result.ending_id,
                stops: done.result_route.length, vitality: record.detail.vitality});
        }
        assert(errors.length === 0, errors);
        return {passed: true, simulation: 'production browser bridge + real TLS WebSocket, simulated Godot callback',
            size: scenario.size, seed: '42', room, matchId: scenario.matchId, steps, paths, phases, reconnects, results, errors,
            offers: {relic: offerPhases.relic.size, grand: offerPhases.grand.size}, previews: [...previewedSeats],
            seconds: (Date.now() - start) / 1000};
    } catch (error) {
        return {passed: false, size: scenario.size, room, steps, paths, revision, currentMove, reconnects,
            errors, error: String(error), seconds: (Date.now() - start) / 1000};
    } finally {
        for (const context of contexts) await context.close();
    }
}
