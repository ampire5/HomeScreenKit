import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {test} from 'node:test';
import {createContext, runInContext} from 'node:vm';

const script = readFileSync(new URL('../Sources/HomeScreenWeb/WebUI/grid.js', import.meta.url), 'utf8');

function eventTarget() {
    const listeners = new Map(), attributes = new Map();
    return {
        dataset: {}, style: {},
        removeAttribute(name) { attributes.delete(name); },
        remove() {},
        classList: {toggle() {}},
        addEventListener(type, handler) {
            if (!listeners.has(type)) listeners.set(type, []);
            listeners.get(type).push(handler);
        },
        dispatch(type, data) {
            const event = {defaultPrevented: false, preventDefault() { this.defaultPrevented = true; }, ...data};
            for (const handle of listeners.get(type) ?? []) handle(event);
            return event.defaultPrevented;
        },
        setAttribute(name, value) { attributes.set(name, value); },
        getAttribute(name) { return attributes.get(name); },
        querySelectorAll() { return []; },
        append() {},
        prepend() {},
        replaceChildren() {},
    };
}

function loadGrid() {
    const elements = new Map();
    const getElementById = id => {
        if (!elements.has(id)) elements.set(id, eventTarget());
        return elements.get(id);
    };
    getElementById('folderOrder').querySelector = () => eventTarget();
    getElementById('grid').clientWidth = 1000;
    getElementById('linkSize').setAttribute('aria-pressed', 'true');
    const slider = getElementById('size');
    Object.assign(slider, {value: '177', min: '60', max: '480'});
    Object.defineProperty(slider, 'valueAsNumber', {get: () => Number(slider.value)});

    const messages = [];
    const document = Object.assign(eventTarget(), {
        getElementById,
        createElement: () => eventTarget(),
        createElementNS: () => eventTarget(),
        body: {dataset: {bridgeName: 'grid', itemName: 'file', itemsName: 'files'}},
    });
    const window = Object.assign(eventTarget(), {
        webkit: {messageHandlers: {grid: {postMessage: value => messages.push(value)}}},
    });
    const context = createContext({ setTimeout, clearTimeout,
        document,
        window,
        performance,
        ResizeObserver: class { observe() {} },
        requestAnimationFrame: () => 1,
        cancelAnimationFrame() {},
    });
    runInContext(script, context);
    const reset = (gen, place) => window.pilot.reset({gen, place, title: 'Folder', total: 0, folders: 0});
    reset(1, 41);
    const viewport = getElementById('viewport');
    return {
        wheel: (deltaY, {metaKey = true, deltaMode = 0} = {}) => viewport.dispatch('wheel', {deltaY, metaKey, deltaMode}),
        pinch: (type, scale) => viewport.dispatch('gesture' + type, {scale}),
        sizes: () => messages.filter(message => message.op === 'size').map(({value, place}) => [value, place]),
        document, window, reset, messages, context,
    };
}

test('Command wheel accumulates signed precise travel and steps by columns', () => {
    const grid = loadGrid();
    assert.equal(grid.wheel(-100, {metaKey: false}), false);
    assert.equal(grid.wheel(-27), true);
    assert.equal(grid.wheel(15), true);
    assert.equal(grid.wheel(-27), true);
    assert.deepEqual(grid.sizes(), []);
    grid.wheel(-1);
    grid.wheel(1, {deltaMode: 1});
    grid.wheel(-2, {deltaMode: 1});
    assert.deepEqual(grid.sizes(), [[241, 41], [190, 41], [325, 41]]);
});

test('pinch uses incremental scale, with a fresh gesture after end or cancel', () => {
    const grid = loadGrid();
    assert.equal(grid.pinch('start', 1), true);
    assert.equal(grid.pinch('change', 1.10), true);
    assert.equal(grid.pinch('change', 1.05), true);
    assert.deepEqual(grid.sizes(), []);
    grid.pinch('change', 1.20);
    assert.deepEqual(grid.sizes(), [[241, 41]]);
    assert.equal(grid.pinch('end', 1.20), true);
    assert.equal(grid.pinch('change', 1.80), false);
    grid.pinch('start', 1);
    grid.pinch('change', 0.90);
    grid.pinch('cancel', 0.90);
    grid.pinch('start', 1);
    grid.pinch('change', 0.94);
    assert.deepEqual(grid.sizes(), [[241, 41]]);
    grid.pinch('change', 0.85);
    assert.deepEqual(grid.sizes(), [[241, 41], [190, 41]]);
});

test('moving to another place or parking clears pending gesture travel', () => {
    const grid = loadGrid();
    grid.wheel(-30);
    grid.reset(2, 42);
    grid.wheel(-10);
    assert.deepEqual(grid.sizes(), []);
    grid.pinch('start', 1);
    grid.pinch('change', 1.10);
    grid.window.pilot.park({gen: 2, retain: true});
    assert.equal(grid.wheel(-100), false);
    grid.reset(3, 42);
    assert.equal(grid.pinch('change', 1.20), false);
    grid.wheel(-30);
    assert.deepEqual(grid.sizes(), []);
    grid.wheel(-10);
    assert.deepEqual(grid.sizes(), [[241, 42]]);
});

test('Favorites drag emits one native reorder and rejects a replaced sidebar', () => {
    const {document, context, messages} = loadGrid();
    runInContext(`
        sideState.rev = 11;
        sideState.total = 4;
        side.inert = false;
        sidePane.scrollTop = 0;
        sidePane.getBoundingClientRect = () => ({top:0, bottom:200, left:0, right:200});
        sideRows.set(0, {i:0, favoriteHeading:true});
        sideRows.set(1, {i:1, depth:0, favoriteID:'one'});
        sideRows.set(2, {i:2, depth:0, favoriteID:'two'});
        sideRows.set(3, {i:3, depth:1});
    `, context);
    document.createElement = () => ({style:{}, setAttribute(){}, remove(){}});
    const pane = runInContext('sidePane', context);
    const action = {closest: () => ({dataset:{sideIndex:'1'}})};
    const event = {target:{closest: () => action}, dataTransfer:{setData(){}}, clientX:20, clientY:125};
    const moves = () => messages.filter(message => message.action === 'moveFavorite');
    pane.dispatch('dragstart', event);
    assert.equal(pane.dispatch('dragover', event), true);
    assert.equal(pane.dispatch('drop', event), true);
    pane.dispatch('drop', event);
    assert.equal(moves().length, 1);
    const {favoriteID, anchorID, after, rev} = moves()[0];
    assert.deepEqual([favoriteID, anchorID, after, rev], ['one', 'two', true, 11]);
    pane.dispatch('dragstart', event);
    runInContext('sideState.rev++', context);
    assert.equal(pane.dispatch('drop', event), false);
    assert.equal(moves().length, 1);
});

test('scroll and thumbnail replies leave retained labels and geometry alone until a real change', () => {
    const {context, document, window} = loadGrid();
    const viewport = document.getElementById('viewport');
    Object.assign(viewport, {clientHeight: 400, scrollHeight: 3000});
    document.getElementById('grid').offsetTop = 0;
    const render = () => runInContext('render()', context);
    window.pilot.reset({gen: 2, place: 41, title: 'Folder', total: 100, folders: 0});
    render();
    const item = {i: 5, name: 'Picture', detail: '200 KB', selected: false};
    const patch = entry => window.pilot.patch({gen: 2, items: [entry]});
    patch(item);
    const view = runInContext('cards.get(5)', context);
    let labels = 0, positions = 0;
    Object.defineProperty(view.name, 'textContent', {set() { labels++; }});
    Object.defineProperty(view.card.style, 'transform', {set() { positions++; }});
    viewport.scrollTop = 170;
    document.activeElement = viewport;
    runInContext('active = 5', context);
    render();
    assert.equal(viewport.getAttribute('aria-activedescendant'), 'card-5');
    patch({...item, src: 'home-window://test/5'});
    patch({i: 5, src: 'home-window://test/5'});
    view.img.dispatch('load');
    render();
    assert.equal(view.img.src, 'home-window://test/5');
    assert.equal(labels, 0);
    assert.equal(positions, 0);
    patch({i: 5, name: 'Renamed', selected: true});
    assert.equal(view.card.getAttribute('aria-label'), 'Renamed, 200 KB');
    assert.equal(view.card.getAttribute('aria-selected'), 'true');
    document.getElementById('size').value = '241';
    document.getElementById('size').dispatch('input');
    render();
    assert.equal(positions, 1);
});

test('FileView toolbar switches in place and opens its native menu from the header', () => {
    const {document, window, reset, messages} = loadGrid();
    const toolbar = document.getElementById('fileView');
    window.pilot.toolbarStyle('B');
    assert.equal(toolbar.dataset.toolbarStyle, 'B');
    reset(2, 42);
    window.pilot.toolbarStyle('unknown');
    assert.equal(toolbar.dataset.toolbarStyle, 'B');
    window.pilot.toolbarStyle('A');
    assert.equal(toolbar.dataset.toolbarStyle, 'A');

    const header = {closest: selector => selector === '#fileView > header' ? toolbar : null};
    assert.equal(document.dispatch('contextmenu', {target: header, clientX: 52, clientY: 24}), true);
    const control = {closest: () => toolbar};
    assert.equal(document.dispatch('dblclick', {target: control}), false);
    assert.equal(document.dispatch('dblclick', {target: header, metaKey: true}), false);
    assert.equal(document.dispatch('dblclick', {target: header}), true);
    assert.equal(messages.filter(m => m.op === 'zoomWindow').length, 1);
    const menu = messages.find(message => message.op === 'toolbarStyle');
    assert.deepEqual([menu.x, menu.y], [52, 24]);
});

test('Folder search moves focus to results and opens once per Enter press', () => {
    const {context, document, messages} = loadGrid();
    const search = document.getElementById('sideSearch');
    const pane = document.getElementById('sidePane');
    pane.focus = () => { document.activeElement = pane; };
    pane.scrollTop = 0;
    pane.clientHeight = 100;
    document.activeElement = search;
    runInContext(`
        sideDraft = 'Lake';
        sideState.total = 3;
        sideRows.set(0, {i:0, kind:'section'});
        sideRows.set(1, {i:1, kind:'folder'});
        sideRows.set(2, {i:2, kind:'folder'});
    `, context);

    assert.equal(search.dispatch('keydown', {key:'ArrowDown', isComposing:true}), false);
    assert.equal(search.dispatch('keydown', {key:'ArrowDown', shiftKey:true}), false);
    assert.equal(search.dispatch('keydown', {key:'ArrowDown'}), true);
    assert.equal(document.activeElement, pane);
    assert.equal(runInContext('sideFocused', context), 1);
    assert.equal(pane.dispatch('keydown', {key:'ArrowDown'}), true);
    assert.equal(pane.dispatch('keydown', {key:'Enter', metaKey:true}), true);
    assert.equal(pane.dispatch('keydown', {key:'Enter', metaKey:true, repeat:true}), true);
    assert.deepEqual(messages.filter(message => message.action === 'newTab').map(message => message.i), [2]);
});

test('Control-clicks on a folder do not navigate or select it', () => {
    const {context, document, messages} = loadGrid();
    const row = {dataset:{sideIndex:'0'}};
    const card = {dataset:{i:'0'}};
    const pane = document.getElementById('sidePane');
    const viewport = document.getElementById('viewport');
    runInContext("sideRows.set(0, {i:0, kind:'folder'}); model.total = 1;", context);
    const click = {target:{closest: selector => selector === '.card' ? card : row}, button:0, ctrlKey:true, detail:1};
    pane.dispatch('click', click);
    viewport.dispatch('click', click);
    viewport.dispatch('dblclick', click);
    assert.equal(messages.some(message => ['select','open','newTab'].includes(message.op) ||
        message.action === 'open'), false);
});
