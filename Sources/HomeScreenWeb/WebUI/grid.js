'use strict';
const byID = id => document.getElementById(id);
const {itemName, itemsName, globalSearch, bridgeName} = document.body.dataset;
const titleCase = text => text.charAt(0).toUpperCase() + text.slice(1);
const linkSizeLabel = 'Link folder and ' + itemName + ' sizes';
byID('linkSize').setAttribute('aria-label', linkSizeLabel);
byID('linkSize').title = linkSizeLabel;
byID('photoLabel').textContent = titleCase(itemsName);
byID('scopeAll').textContent = globalSearch ?? '';
const viewport = byID('viewport');
const grid = byID('grid');
const folderCards = byID('folderCards');
const photoCards = byID('photoCards');
const gap = 12;
const maxRange = 240;
const bridge = window.webkit?.messageHandlers?.[bridgeName];
const send = message => {
    try { return Promise.resolve(bridge?.postMessage(message)); }
    catch (error) { return Promise.reject(error); }
};
const emit = message => { void send(message).catch(() => {}); };
const side = byID('sidebar');
const sidePane = byID('sidePane');
const sideList = byID('sideList');
const sideSearch = byID('sideSearch');
const folderOrder = byID('folderOrder');
const folderOrderButtons = [...folderOrder.querySelectorAll('button')];
const folderCount = folderOrder.querySelector('output');
const folderOrderLabels = {rank: 'Best', name: 'Name', path: 'Path', date: 'Date'};
const folderOrders = [{sort: 'rank', ascending: true}, {sort: 'name', ascending: true}];
let sideSearchID = 0, pendingSideSearch = 0;
const sideTongue = byID('sideTongue');
const sideGrip = byID('sideGrip');
const sideRowHeight = 38;
const sideNodes = new Map();
const sideRows = new Map();
let favoriteDrag, favoriteMarker, favoriteDragClick = false;
const iconPaths = {
    search: 'M16 10a6 6 0 1 1-12 0 6 6 0 1 1 12 0 M14.5 14.5 20 20',
    collapse: 'M6 9 12 3 18 9 M6 15 12 21 18 15',
    sessions: 'M3 7l9-4 9 4-9 4z M3 12l9 4 9-4 M3 17l9 4 9-4',
    recent: 'M21 12a9 9 0 1 1-18 0 9 9 0 1 1 18 0M12 6v6l4 2',
    home: 'M3 10 12 3 21 10V21H14V14H10V21H3Z',
    folder: 'M3 19V5h7l2 3h9v11H3Z M3 10h18',
    favorite: 'm12 3 2.7 5.5 6.1.9-4.4 4.3 1 6.1-5.4-2.9-5.4 2.9 1-6.1-4.4-4.3 6.1-.9Z',
    place: 'M3 15 6 6h12l3 9v4H3Z M3 15h18 M16 17h2',
    source: 'M3 4h7v7H3z M14 4h7v7h-7z M3 15h7v5H3z M14 15h7v5h-7z',
    panel: 'M3 4h18v16H3z M9 4v16 M5 8h2 M5 12h2',
    locate: 'M12 2v4 M12 18v4 M2 12h4 M18 12h4 M18 12a6 6 0 1 1-12 0 6 6 0 0 1 12 0Z',
    add: 'M3 19V5h7l2 3h9v11H3Z M9 13h6 M12 10v6',
    down: 'm5 9 7 7 7-7',
    right: 'm9 5 7 7-7 7',
    left: 'm15 5-7 7 7 7'
};
function icon(kind) {
    const svg = document.createElementNS('http://www.w3.org/2000/svg', 'svg');
    svg.setAttribute('viewBox', '0 0 24 24');
    svg.setAttribute('fill', 'none');
    svg.setAttribute('stroke', 'currentColor');
    svg.setAttribute('stroke-width', '1.6');
    svg.setAttribute('stroke-linecap', 'round');
    svg.setAttribute('stroke-linejoin', 'round');
    svg.setAttribute('aria-hidden', 'true');
    const path = document.createElementNS(svg.namespaceURI, 'path');
    path.setAttribute('d', Object.hasOwn(iconPaths, kind) ? iconPaths[kind] : iconPaths.folder);
    svg.append(path);
    return svg;
}
let sideState = {rev: -1, total: 0, current: -1, visible: false, query: '', global: false, busy: false};
let sideFrame = 0, sideStart = -1, sideEnd = -1, sideRequested = '', sideQueued, sideInFlight = false;
let sideWidth = 264, sideWidthSet = false, sideFocused = -1, sideReveal = false, sideDraft = '';
let sideGlobal = false, sideSearching = false, treeTop = 0, sidePeeking = false, hideTimer = 0, searchTimer = 0;
let restoreTreeTop = false, sidePointerDistance = 1;
let sideAncestors = [], sidePathExpanded = false, sideBranchKey = '', sideBranchRevision = -1;
let sideParkedFocus;
let sideDrag, edgeQuiet = false, pointerEntered = false, gridScrollTimer = 0, gridScrollKey = '';

function sideMessage(action, values = {}) {
    return {op: 'side', action, i: -1, rev: sideState.rev, query: sideDraft,
        global: sideGlobal, ...folderOrders[Number(sideGlobal)], searchID: sideSearchID,
        start: 0, count: 0, ...values};
}

function sideEmit(action, values) {
    emit(sideMessage(action, values));
}

// AppKit can activate a tab while WebKit still holds animation frames.
// Coalesce work from actual messages in that case. No polling in idle or parked tabs.
let parked = false;
function scheduleSide() {
    if (parked) return;
    if (document.hidden) {
        if (sideFrame > 0) cancelAnimationFrame(sideFrame);
        if (sideFrame === -1) return;
        sideFrame = -1;
        queueMicrotask(() => { if (sideFrame === -1) renderSide(); });
    } else if (!sideFrame) sideFrame = requestAnimationFrame(renderSide);
}

function showSide() {
    side.classList.toggle('overlay', !sideState.visible);
    side.classList.toggle('peek', sidePeeking);
    side.inert = !sideState.visible && !sidePeeking;
    side.hidden = sideState.rev < 0;
    sideTongue.hidden = sideState.visible || sidePeeking || sideState.rev < 0 || sidePointerDistance === 1;
    if (!side.inert) scheduleSide();
}

function peekSide() {
    if (sideState.visible || sideState.rev < 0) return;
    clearTimeout(hideTimer);
    sidePeeking = true;
    pointerEntered = false;
    showSide();
}

function stopPeek() {
    const hadFocus = side.contains(document.activeElement);
    endFavoriteDrag();
    clearTimeout(hideTimer);
    sidePeeking = false;
    edgeQuiet = true;
    showSide();
    if (hadFocus) {
        const target = byID('fileView').hidden ? sideTongue : viewport;
        target.focus({preventScroll:true});
    }
}

function resizeSide(width, local) {
    sideWidth = clamp(width, 188, 440);
    if (local) sideWidthSet = true;
    document.body.style.setProperty('--side-width', sideWidth + 'px');
    sideGrip.setAttribute('aria-valuenow', sideWidth);
}

function sidebar(next) {
    if (!next || next.rev < sideState.rev) return;
    if (pendingSideSearch) {
        if (next.searchID !== pendingSideSearch || searchTimer) return;
        pendingSideSearch = 0;
    }
    const wasVisible = sideState.visible;
    const previousFocus = document.activeElement;
    const hadFocus = side.contains(previousFocus);
    const previousCurrent = sideState.current;
    if (next.rev !== sideState.rev || next.visible !== wasVisible) endFavoriteDrag();
    if (next.rev !== sideState.rev) {
        sideRows.clear();
        sideRequested = '';
        sideQueued = null;
    }
    sideState = next;
    if (!sideWidthSet && next.width > 0) resizeSide(next.width, false);
    sideDraft = next.query || '';
    sideGlobal = globalSearch !== undefined && Boolean(next.global);
    if (sideSearch.value !== sideDraft) sideSearch.value = sideDraft;
    if (sideDraft || sideGlobal) sideSearching = true;
    if (next.visible !== wasVisible) {
        sidePeeking = false;
        edgeQuiet = true;
    }
    sideList.style.height = Math.max(0, next.total) * sideRowHeight + 'px';
    updateSideSearch();
    const restoringTree = restoreTreeTop && !next.query && !next.global && !next.busy;
    if (restoringTree) {
        restoreTreeTop = false;
        sidePane.scrollTop = treeTop;
    }
    showSide();
    if (wasVisible && !next.visible && hadFocus) {
        sideParkedFocus = previousFocus;
        finishSideDrag();
        viewport.focus({preventScroll: true});
    } else if (!wasVisible && next.visible && sideParkedFocus) {
        const target = sideParkedFocus.isConnected && !sideParkedFocus.closest('[hidden]') ? sideParkedFocus : sidePane;
        sideParkedFocus = undefined;
        target.focus({preventScroll: true});
    }
    if (next.current !== previousCurrent && sideFocused >= next.total) sideFocused = next.current;
    if (!next.busy && next.current >= 0 && (sideReveal || next.current !== previousCurrent)) {
        sideReveal = false;
        sideFocused = next.current;
        if (restoringTree) return;
        // Leave room for the ancestor strip that arrives with the first tree range.
        const y = next.current * sideRowHeight;
        if (y + sideRowHeight > sidePane.scrollTop + sidePane.clientHeight) {
            sidePane.scrollTop = Math.max(0, y - sidePane.clientHeight / 2);
        }
        scrollSideTo(next.current);
    }
}

function paintSideBranch() {
    const branch = byID('sideBranch');
    branch.hidden = sideSearching || !sideAncestors.length;
    if (branch.hidden) return;
    const key = JSON.stringify([sideAncestors, sidePathExpanded]);
    if (key === sideBranchKey) return;
    sideBranchKey = key;
    const [parent, ...ancestors] = sideAncestors;
    const path = byID('sidePath'), list = byID('sideAncestors');
    path.hidden = !ancestors.length;
    path.setAttribute('aria-expanded', String(Boolean(ancestors.length && sidePathExpanded)));
    list.hidden = !ancestors.length || !sidePathExpanded;
    paintBranchButton(byID('sideParent'), parent, 'left');
    if (!list.hidden) {
        list.replaceChildren(...ancestors.reverse().map(item => {
            const button = document.createElement('button');
            button.type = 'button';
            paintBranchButton(button, item, 'folder');
            return button;
        }));
    }
}

function paintBranchButton(button, ancestor, glyph) {
    const label = document.createElement('span');
    label.textContent = ancestor.name;
    button.dataset.ancestor = ancestor.i;
    button.title = 'Reveal ' + ancestor.name + ' in the folder tree';
    button.replaceChildren(icon(glyph), label);
}

function updateSideSearch() {
    paintSideBranch();
    byID('sideScope').hidden = !sideSearching || globalSearch === undefined;
    byID('sideFold').hidden = Boolean(sideDraft);
    byID('scopeHere').setAttribute('aria-pressed', String(!sideGlobal));
    byID('scopeAll').setAttribute('aria-pressed', String(sideGlobal));
    const hasQuery = Boolean(sideDraft.trim());
    const waiting = pendingSideSearch || sideState.busy;
    folderOrder.hidden = !hasQuery;
    if (hasQuery) {
        const {sort, ascending} = folderOrders[Number(sideGlobal)];
        for (const button of folderOrderButtons) {
            const key = button.dataset.order, selected = key === sort;
            button.hidden = sideGlobal ? key === 'rank' : key === 'date';
            button.setAttribute('aria-pressed', String(selected));
            const label = folderOrderLabels[key] + (selected && key !== 'rank' ? (ascending ? ' ↑' : ' ↓') : '');
            if (label !== button.textContent) button.textContent = label;
        }
        folderCount.value = waiting ? '' : (sideState.resultCount ?? sideState.total);
    }
    const status = byID('sideStatus');
    status.textContent = waiting && hasQuery ? 'Searching…' : hasQuery && !sideState.total ? 'No matching folders' : '';
    status.hidden = !status.textContent;
    sideSearch.placeholder = sideGlobal ? 'Search ' + globalSearch : 'Find folders　/';
    sideSearch.title = sideGlobal ? 'Find folder in ' + globalSearch + ' (⇧/)' : 'Find folder in this tree (/)';
}

function sendFolderSearch() {
    clearTimeout(searchTimer);
    searchTimer = 0;
    sideEmit('search');
}

function searchSide(immediate) {
    endFavoriteDrag();
    pendingSideSearch = ++sideSearchID;
    sideFocused = -1;
    sideRows.clear();
    sideRequested = '';
    sideQueued = null;
    sidePane.scrollTop = 0;
    sideList.style.height = '0px';
    clearTimeout(searchTimer);
    if (immediate) sendFolderSearch();
    else searchTimer = setTimeout(sendFolderSearch, 120);
    updateSideSearch();
    scheduleSide();
}

function focusSearch(global) {
    if (global && globalSearch === undefined) return;
    if (!sideSearching) treeTop = sidePane.scrollTop;
    sideSearching = true;
    if (sideGlobal !== Boolean(global)) {
        sideGlobal = Boolean(global);
        searchSide(true);
    }
    peekSide();
    updateSideSearch();
    sideSearch.focus({preventScroll: true});
    sideSearch.select();
}

function exitSideSearch() {
    sideDraft = '';
    sideSearch.value = '';
    sideGlobal = false;
    sideSearching = false;
    restoreTreeTop = true;
    searchSide(true);
    sidePane.focus({preventScroll: true});
    sidePane.scrollTop = treeTop;
}

function requestSide() {
    if (sideInFlight || !sideQueued || side.inert) return;
    const request = sideQueued;
    sideQueued = null;
    sideInFlight = true;
    void send(request).then(result => {
        if (pendingSideSearch || result?.rev !== sideState.rev || !Array.isArray(result.rows)) return;
        if (result.first === Math.floor(sidePane.scrollTop / sideRowHeight)) {
            sideAncestors = Array.isArray(result.ancestors) ? result.ancestors : [];
            sideBranchRevision = result.rev;
            const newlyPinned = byID('sideBranch').hidden && !sideSearching && sideAncestors.length > 0;
            const bottom = (sideFocused + 1) * sideRowHeight;
            const inView = bottom > sidePane.scrollTop && bottom <= sidePane.scrollTop + sidePane.clientHeight + 1;
            paintSideBranch();
            if (newlyPinned && inView && sideFocused >= 0) scrollSideTo(sideFocused);
        }
        for (const row of result.rows) {
            if (row.i >= sideStart && row.i < sideEnd) sideRows.set(row.i, row);
        }
        scheduleSide();
    }).catch(() => {}).finally(() => {
        sideInFlight = false;
        requestSide();
    });
}

function makeSideRow(index) {
    const row = document.createElement('div');
    row.className = 'sideRow';
    row.id = 'side-row-' + index;
    row.dataset.sideIndex = index;
    row.setAttribute('role', 'treeitem');
    const twist = document.createElement('button');
    twist.className = 'sideTwist';
    twist.type = 'button';
    twist.tabIndex = -1;
    twist.dataset.sideAction = 'toggle';
    const action = document.createElement('button');
    action.className = 'sideAction';
    action.type = 'button';
    action.tabIndex = -1;
    action.dataset.sideAction = 'open';
    const icon = document.createElement('span');
    icon.className = 'sideIcon';
    icon.setAttribute('aria-hidden', 'true');
    const text = document.createElement('span');
    text.className = 'sideText';
    const name = document.createElement('span');
    name.className = 'sideName';
    const subtitle = document.createElement('small');
    subtitle.className = 'sideSubtitle';
    text.append(name, subtitle);
    action.append(icon, text);
    row.append(twist, action);
    row.style.top = index * sideRowHeight + 'px';
    sideList.append(row);
    return {row, twist, action, icon, name, subtitle};
}

function paintSideRow(index, item, node) {
    const current = item.current || index === sideState.current;
    if (node.model === item && node.current === current) return;
    node.model = item;
    node.current = current;
    const {row, twist, action, icon: graphic, name, subtitle} = node;
    row.style.setProperty('--indent', Math.min(8, item.depth || 0) * 7 + 'px');
    row.classList.toggle('current', Boolean(current));
    row.classList.toggle('sectionRow', item.kind === 'section');
    if (current) row.setAttribute('aria-current', 'location');
    else row.removeAttribute('aria-current');
    row.setAttribute('aria-level', (item.depth || 0) + 1);
    row.setAttribute('aria-label', [item.name, item.subtitle].filter(Boolean).join(', '));
    twist.style.visibility = item.expandable ? 'visible' : 'hidden';
    twist.replaceChildren(icon(item.expanded ? 'down' : 'right'));
    twist.title = item.expanded ? 'Collapse' : 'Expand';
    twist.setAttribute('aria-label', twist.title + ' ' + item.name);
    if (item.expandable) row.setAttribute('aria-expanded', String(Boolean(item.expanded)));
    else row.removeAttribute('aria-expanded');
    action.disabled = item.kind === 'section';
    action.draggable = Boolean(item.favoriteID);
    graphic.className = 'sideIcon ' + (Object.hasOwn(iconPaths, item.kind) ? item.kind : '');
    if (item.kind === 'section') graphic.replaceChildren();
    else graphic.replaceChildren(icon(item.kind));
    name.textContent = item.name;
    subtitle.textContent = item.subtitle || '';
    subtitle.hidden = !item.subtitle;
    action.title = [item.name, item.subtitle].filter(Boolean).join(' · ');
}

function renderSide() {
    sideFrame = 0;
    if (side.inert || side.hidden) return;
    const first = Math.floor(sidePane.scrollTop / sideRowHeight);
    const visible = Math.ceil(sidePane.clientHeight / sideRowHeight) + 1;
    sideStart = Math.max(0, first - 8);
    sideEnd = pendingSideSearch ? 0 : Math.min(sideState.total, sideStart + Math.min(150, visible + 16));
    for (const [index, node] of sideNodes) {
        if (index >= sideStart && index < sideEnd && sideRows.has(index)) continue;
        node.row.remove();
        sideNodes.delete(index);
    }
    for (const index of sideRows.keys()) if (index < sideStart || index >= sideEnd) sideRows.delete(index);
    for (let i = sideStart; i < sideEnd; i++) {
        const item = sideRows.get(i);
        if (!item) continue;
        let node = sideNodes.get(i);
        if (!node) {
            node = makeSideRow(i);
            sideNodes.set(i, node);
        }
        paintSideRow(i, item, node);
    }
    const focused = sideNodes.get(sideFocused >= 0 ? sideFocused : sideState.current);
    for (const node of sideNodes.values()) {
        const selected = node === focused;
        node.row.classList.toggle('keyboard', selected);
        node.row.setAttribute('aria-selected', String(selected));
    }
    if (focused) sidePane.setAttribute('aria-activedescendant', focused.row.id);
    else sidePane.removeAttribute('aria-activedescendant');
    const key = [sideState.rev, sideStart, sideEnd, first].join('/');
    if (sideEnd > sideStart && key !== sideRequested) {
        sideRequested = key;
        sideQueued = sideMessage('range', {start: sideStart, count: sideEnd - sideStart, first});
        requestSide();
    }
}

function scrollSideTo(index) {
    const y = index * sideRowHeight;
    if (y < sidePane.scrollTop) sidePane.scrollTop = y;
    else if (y + sideRowHeight > sidePane.scrollTop + sidePane.clientHeight) {
        sidePane.scrollTop = y + sideRowHeight - sidePane.clientHeight;
    }
    scheduleSide();
}

byID('sideBranch').addEventListener('click', event => {
    if (event.target.closest('#sidePath')) {
        sidePathExpanded = !sidePathExpanded;
        paintSideBranch();
        return;
    }
    const button = event.target.closest('[data-ancestor]');
    if (!button || sideBranchRevision !== sideState.rev) return;
    sideFocused = Number(button.dataset.ancestor);
    sidePathExpanded = false;
    sidePane.focus({preventScroll: true});
    sidePane.scrollTop = sideFocused * sideRowHeight;
    paintSideBranch();
    scheduleSide();
});
function endFavoriteDrag() {
    favoriteDrag = undefined;
    favoriteMarker?.remove();
}

function favoriteDrop(event) {
    if (!favoriteDrag || favoriteDrag.rev !== sideState.rev || side.inert || pendingSideSearch) return;
    const rect = sidePane.getBoundingClientRect();
    if (event.clientY < rect.top || event.clientY >= rect.bottom ||
        event.clientX < rect.left || event.clientX >= rect.right) return;
    const y = event.clientY - rect.top + sidePane.scrollTop;
    const index = Math.floor(y / sideRowHeight);
    const item = sideRows.get(index);
    if (!item) return;
    let anchor = item, after = false, boundary = index;
    if (item.favoriteHeading) {
        boundary = index + 1;
        anchor = sideRows.get(boundary);
        if (!anchor?.favoriteID) return;
    } else if (!item.favoriteID || y / sideRowHeight >= index + .5) {
        // The lower half and expanded children insert after the whole branch.
        let rootIndex = index;
        while (anchor.depth > 0) {
            anchor = sideRows.get(--rootIndex);
            if (!anchor) return;
        }
        if (!anchor.favoriteID) return;
        after = true;
        boundary = Math.max(index, rootIndex) + 1;
        while (sideRows.get(boundary)?.depth > 0) boundary++;
        if (boundary < sideState.total && !sideRows.has(boundary)) return;
    }
    if (favoriteDrag.favoriteID === anchor.favoriteID) return;
    return {anchor, after, boundary};
}

sidePane.addEventListener('pointerdown', () => { favoriteDragClick = false; });
sidePane.addEventListener('dragstart', event => {
    const action = event.target.closest('[data-side-action="open"]');
    const index = Number(action?.closest('[data-side-index]')?.dataset.sideIndex);
    const item = sideRows.get(index);
    if (!action || !item?.favoriteID || side.inert || pendingSideSearch) return;
    favoriteDrag = {i: index, favoriteID: item.favoriteID, rev: sideState.rev};
    favoriteDragClick = true;
    event.dataTransfer.effectAllowed = 'move';
    event.dataTransfer.setData('application/x-homescreen-favorite', 'move');
});
sidePane.addEventListener('dragover', event => {
    const drop = favoriteDrop(event);
    if (!drop) {
        favoriteMarker?.remove();
        return;
    }
    event.preventDefault();
    event.dataTransfer.dropEffect = 'move';
    if (!favoriteMarker) {
        favoriteMarker = document.createElement('div');
        favoriteMarker.setAttribute('aria-hidden', 'true');
        favoriteMarker.style.cssText = 'position:absolute;inset-inline:4px;z-index:1;height:2px;' +
            'pointer-events:none;background:#b9dbff;border-radius:1px';
    }
    favoriteMarker.style.top = (drop.boundary * sideRowHeight - 1) + 'px';
    if (!favoriteMarker.isConnected) sideList.append(favoriteMarker);
});
sidePane.addEventListener('dragleave', event => {
    if (!event.relatedTarget || !sidePane.contains(event.relatedTarget)) favoriteMarker?.remove();
});
sidePane.addEventListener('drop', event => {
    const drop = favoriteDrop(event);
    if (drop) {
        event.preventDefault();
        sideEmit('moveFavorite', {...favoriteDrag, anchor: drop.anchor.i,
            anchorID: drop.anchor.favoriteID, after: drop.after});
    }
    endFavoriteDrag();
});
document.addEventListener('dragend', endFavoriteDrag);
sidePane.addEventListener('scroll', scheduleSide, {passive: true});
new ResizeObserver(scheduleSide).observe(sidePane);
sidePane.addEventListener('click', event => {
    if (favoriteDragClick && event.detail > 0) return;
    const row = event.target.closest('[data-side-index]');
    if (pendingSideSearch || !row || !sideRows.has(Number(row.dataset.sideIndex)) ||
        event.detail > 1 || event.button !== 0 || event.ctrlKey) return;
    sideFocused = Number(row.dataset.sideIndex);
    sidePane.focus({preventScroll: true});
    scheduleSide();
    const op = event.target.closest('[data-side-action]')?.dataset.sideAction;
    if (op === 'toggle') sideEmit('toggle', {i: sideFocused});
    else if (op === 'open') sideEmit(event.metaKey ? 'newTab' : 'open', {i: sideFocused});
});
sidePane.addEventListener('auxclick', event => {
    const action = event.target.closest('[data-side-action="open"]');
    if (pendingSideSearch || !action || event.button !== 1) return;
    const i = Number(action.closest('[data-side-index]').dataset.sideIndex);
    if (!sideRows.has(i)) return;
    event.preventDefault();
    sideEmit('newTab', {i});
});
sidePane.addEventListener('keydown', event => {
    if (event.isComposing || pendingSideSearch || (event.metaKey && ['ArrowUp','ArrowDown'].includes(event.key))) return;
    const current = sideFocused >= 0 ? sideFocused : Math.max(0, sideState.current);
    const item = sideRows.get(current);
    if (!sideState.total) return;
    if (['ArrowUp', 'ArrowDown', 'Home', 'End'].includes(event.key)) {
        event.preventDefault();
        const step = event.key === 'ArrowUp' ? -1 : 1;
        const requested = event.key === 'Home' ? 0 : event.key === 'End' ? sideState.total - 1 : current + step;
        sideFocused = clamp(requested, 0, sideState.total - 1);
        while (sideRows.get(sideFocused)?.kind === 'section' && sideFocused + step >= 0 && sideFocused + step < sideState.total) {
            sideFocused += step;
        }
        scrollSideTo(sideFocused);
    } else if (item && event.key === 'Enter' && item.kind !== 'section') {
        event.preventDefault();
        if (event.repeat) return;
        sideEmit(event.metaKey ? 'newTab' : 'open', {i: current});
    } else if (item?.expandable && ((event.key === 'ArrowRight' && !item.expanded) || (event.key === 'ArrowLeft' && item.expanded))) {
        event.preventDefault();
        sideEmit('toggle', {i: current});
    } else if (item?.expanded && event.key === 'ArrowRight' && current + 1 < sideState.total) {
        event.preventDefault();
        sideFocused = current + 1;
        scrollSideTo(sideFocused);
    } else if (item && event.key === 'ArrowLeft' && item.depth > 0) {
        for (let i = current - 1; i >= sideStart; i--) {
            const parent = sideRows.get(i);
            if (!parent || parent.kind === 'section' || parent.depth >= item.depth) continue;
            event.preventDefault();
            sideFocused = i;
            scrollSideTo(i);
            break;
        }
    }
});
sideSearch.addEventListener('focus', () => {
    if (!sideSearching) treeTop = sidePane.scrollTop;
    sideSearching = true;
    updateSideSearch();
});
sideSearch.addEventListener('input', () => {
    if (!sideSearching) treeTop = sidePane.scrollTop;
    sideSearching = true;
    sideDraft = sideSearch.value;
    searchSide(false);
});
sideSearch.addEventListener('keydown', event => {
    if (event.isComposing) return;
    if (event.key === 'ArrowDown' && !event.metaKey && !event.ctrlKey && !event.altKey && !event.shiftKey) {
        if (pendingSideSearch || sideState.busy) return;
        const result = [...sideRows.values()].find(item => item.kind !== 'section');
        if (!result) return;
        event.preventDefault();
        sideFocused = result.i;
        sidePane.focus({preventScroll:true});
        scrollSideTo(sideFocused);
        return;
    }
    if (event.key !== 'Enter' || !sideDraft.trim()) return;
    event.preventDefault();
    if (event.repeat) return;
    if (searchTimer) sendFolderSearch();
    else if (!pendingSideSearch && !sideState.busy) {
        const result = [...sideRows.values()].find(item => item.kind !== 'section');
        if (result) sideEmit(event.metaKey ? 'newTab' : 'open', {i: result.i});
    }
});
byID('scopeHere').addEventListener('click', () => focusSearch(false));
byID('scopeAll').addEventListener('click', () => focusSearch(true));
folderOrder.addEventListener('click', event => {
    const button = event.target.closest('[data-order]');
    if (!button || button.hidden || !sideDraft.trim()) return;
    const sort = button.dataset.order;
    const order = folderOrders[Number(sideGlobal)];
    if (sort === 'rank' && order.sort === sort) return;
    order.ascending = order.sort === sort ? !order.ascending : sort !== 'date';
    order.sort = sort;
    searchSide(true);
});
byID('sideSources').prepend(icon('folder'));
byID('sideSources').append(icon('down'));
byID('sideLocate').append(icon('locate'));
byID('sideField').prepend(icon('search'));
byID('sidePick').prepend(icon('add'));
byID('sideFold').append(icon('collapse'));
byID('sideFold').addEventListener('click', () => sideEmit('fold', {i:-1}));
byID('sideHide').prepend(icon('panel'));
byID('sideSources').addEventListener('click', event => {
    const rect = event.currentTarget.getBoundingClientRect();
    sideEmit('sources', {x: rect.left, y: rect.bottom});
});
byID('sidePick').addEventListener('click', () => sideEmit('pick'));
byID('sideHide').addEventListener('click', () => {
    if (sidePeeking) stopPeek();
    else sideEmit('hide');
});
byID('sideLocate').addEventListener('click', () => {
    clearTimeout(searchTimer);
    searchTimer = pendingSideSearch = 0;
    sideReveal = true;
    sideEmit('reveal', {i: sideState.current});
    if (sideState.current >= 0 && !sideSearching) scrollSideTo(sideState.current);
});
sideTongue.addEventListener('click', peekSide);
side.addEventListener('pointerenter', () => { pointerEntered = true; clearTimeout(hideTimer); });
side.addEventListener('pointerleave', event => {
    if (!sidePeeking || !pointerEntered || event.clientX <= 1 || sideDrag) return;
    clearTimeout(hideTimer);
    hideTimer = setTimeout(() => {
        if (!side.contains(document.activeElement)) stopPeek();
    }, 150);
});
side.addEventListener('focusout', event => {
    if (!sidePeeking || side.matches(':hover') || side.contains(event.relatedTarget) || sideDrag) return;
    clearTimeout(hideTimer);
    hideTimer = setTimeout(stopPeek, 150);
});
document.addEventListener('pointermove', event => {
    if (sideState.visible || sideState.rev < 0) return;
    if (event.clientX > 7) edgeQuiet = false;
    if (sidePeeking) return;
    if (!edgeQuiet && event.clientX <= 1 && !event.buttons) {
        peekSide();
        return;
    }
    const distance = clamp(event.clientX / 150, 0, 1);
    sidePointerDistance = distance;
    sideTongue.style.opacity = (1 - distance) ** 2;
    sideTongue.style.top = clamp(event.clientY - 21, 0, innerHeight - 42) + 'px';
    sideTongue.hidden = distance === 1;
}, {passive: true});
sideGrip.addEventListener('pointerleave', () => {
    if (!sideDrag) sideEmit('endResize');
});
sideGrip.addEventListener('pointerdown', event => {
    if (event.button !== 0) return;
    sideDrag = {id: event.pointerId, x: event.clientX, width: sideWidth};
    document.body.classList.add('sideResizing');
    sideGrip.setPointerCapture(event.pointerId);
});
sideGrip.addEventListener('pointermove', event => {
    if (event.pointerId === sideDrag?.id) resizeSide(sideDrag.width + event.clientX - sideDrag.x, true);
});
function finishSideDrag() {
    if (!sideDrag) return;
    const {id} = sideDrag;
    sideDrag = undefined;
    document.body.classList.remove('sideResizing');
    if (sideGrip.hasPointerCapture(id)) sideGrip.releasePointerCapture(id);
    if (!sideGrip.matches(':hover')) sideEmit('endResize');
}
for (const event of ['pointerup', 'pointercancel', 'lostpointercapture']) {
    sideGrip.addEventListener(event, finishSideDrag);
}
window.addEventListener('blur', finishSideDrag);
sideGrip.addEventListener('keydown', event => {
    if (!['ArrowLeft', 'ArrowRight'].includes(event.key)) return;
    event.preventDefault();
    resizeSide(sideWidth + (event.key === 'ArrowLeft' ? -12 : 12), true);
});

function reportGridScroll() {
    if (model.gen < 0) return;
    const top = viewport.scrollTop;
    const relative = top - grid.offsetTop;
    const index = indicesBetween(relative, relative + viewport.clientHeight, 1)[0] ?? -1;
    const offset = index < 0 ? 0 : position(index).y + grid.offsetTop - top;
    const key = [model.gen, top, index, offset].join('/');
    if (key === gridScrollKey) return;
    gridScrollKey = key;
    emit({op: 'scroll', gen: model.gen, top, anchor: index, offset});
}

const clamp = (value, min, max) => Math.min(max, Math.max(min, value));
const cards = new Map();
const items = new Map();
let model = {gen: -1, title: '', total: 0, folders: 0, phase: '', selection: -1};
function reportGridFocus() {
    emit({op:'gridFocus', gen:model.gen, place:model.place,
          focused:document.activeElement === viewport && !byID('fileView').hidden && !parked});
}
viewport.addEventListener('focus', reportGridFocus);
window.addEventListener('focus', reportGridFocus);
viewport.addEventListener('blur', () => emit({op:'gridFocus', gen:model.gen, place:model.place, focused:false}));
const rowGap = 16;
const sectionHeight = 32;
let sourceSections = [];
const sectionHeaders = new Map();
let photoLayout = {columns: 1, width: 1, media: 1, row: 1};
let folderLayout = photoLayout;
let photosY = 0;
let frame = 0, first = -1, frameRequest = 0, anchor = -1, anchorOffset = 0, active = -1;
let square = false, folded = false, folderY = 0, lastTop = 0, direction = 1;
let folderNavigationX = null;
let layoutDirty = true, rangeKey = '', queuedRange = null, inFlight = false, sequence = 0;
let stats = {}, diagnosticsKey = '';
let wanted = new Set();

function scheduleScroll() {
    // A disjoint viewport has no old pixels to reuse. Submit its demand
    // before the next animation frame, still coalescing same-turn jumps.
    const height = viewport.clientHeight;
    schedule(!layoutDirty && height > 0 && Math.abs(viewport.scrollTop - lastTop) >= height);
}

function schedule(urgent = false) {
    if (parked || byID('fileView').hidden) return;
    if (urgent === true || document.hidden) {
        if (frameRequest > 0) cancelAnimationFrame(frameRequest);
        if (frameRequest === -1) return;
        frameRequest = -1;
        queueMicrotask(() => { if (frameRequest === -1) render(); });
    } else if (!frameRequest) frameRequest = requestAnimationFrame(render);
}

function isCollection() {
    return ['recent','favorites','sessions','places','photos'].includes(model.surface);
}

let folderStyle = 'posters';
let captionMode = 'below', namesBelowFrom = 160, enabledNames = 'auto';
function gridOptions(options) {
    if (!options) return;
    const mode = options.names;
    const style = ['cards', 'list'].includes(options.folderStyle) ? options.folderStyle : 'posters';
    const changed = style !== folderStyle || square !== (options.style === 'square') || captionMode !== mode ||
        byID('metadata').checked !== options.metadata || namesBelowFrom !== options.namesBelowFrom;
    if (!changed) return;
    folderStyle = style;
    square = options.style === 'square';
    captionMode = mode;
    if (mode !== 'off') enabledNames = mode;
    namesBelowFrom = options.namesBelowFrom;
    byID('fit').setAttribute('aria-pressed', String(!square));
    byID('square').setAttribute('aria-pressed', String(square));
    byID('captions').checked = mode !== 'off';
    byID('metadata').checked = options.metadata;
    relayout(true);
}
function changeOption(field, value) {
    emit({op:'gridOption', gen:model.gen, place:model.place, field, value:String(value)});
}
function measureCards(available, target, aspect, collection = false) {
    const columns = Math.max(1, Math.floor((available + gap) / (target + gap)));
    const width = Math.max(1, (available - (columns - 1) * gap) / columns);
    const media = width / aspect;
    const overlay = !collection && (captionMode === 'photo' || (captionMode === 'auto' && width < namesBelowFrom));
    const caption = collection || (!overlay && byID('captions').checked) ? 18 : 0;
    const detail = collection || byID('metadata').checked ? 17 : 0;
    return {columns, width, media, overlay, row: media + 6 + caption + detail + rowGap};
}

function measureFolders(available, slider, aspect) {
    const target = slider.valueAsNumber;
    if (folderStyle === 'posters') return measureCards(available, target, aspect);
    // Interpolate the native GridMetrics small, regular and large sizes around the slider default.
    const normal = Number(slider.defaultValue);
    const scale = (target - normal) / (target < normal ? normal - Number(slider.min) : Number(slider.max) - normal);
    const metric = (small, regular, large) => Math.round(regular + scale * (scale < 0 ? regular - small : large - regular));
    if (folderStyle === 'list') {
        const row = metric(34, 44, 56);
        return {columns: 1, width: available, media: metric(24, 32, 44), row, height: row};
    }
    const {columns, width} = measureCards(available, metric(260, 300, 360), aspect);
    const height = metric(80, 92, 110);
    return {columns, width, media: height - 16, height, row: height + gap};
}

function layoutSourceSections() {
    const sections = [];
    let first = 0, top = 0;
    for (const {title, count} of [...(model.sections ?? []), {title: '', count: model.total}]) {
        const size = Math.min(count, model.total - first);
        if (!Number.isInteger(size) || size <= 0) continue;
        const origin = top + (title ? sectionHeight : 0);
        const bottom = origin + Math.ceil(size / photoLayout.columns) * photoLayout.row;
        sections.push({title, first, end: first + size, top, origin, bottom});
        first += size;
        top = bottom;
        if (first === model.total) break;
    }
    sourceSections = sections;
    return top;
}

// Find the first section whose exclusive end lies beyond the index or grid Y.
function sourceSectionAfter(value, edge) {
    let low = 0, high = sourceSections.length;
    while (low < high) {
        const mid = Math.floor((low + high) / 2);
        if (sourceSections[mid][edge] <= value) low = mid + 1;
        else high = mid;
    }
    return low;
}

function renderDateHeaders(top, bottom) {
    const visible = new Set();
    for (let i = sourceSectionAfter(top, 'bottom'); i < sourceSections.length; i++) {
        const section = sourceSections[i];
        if (section.top >= bottom) break;
        if (!section.title || section.origin <= top) continue;
        visible.add(i);
        let label = sectionHeaders.get(i);
        if (!label) {
            label = document.createElement('div');
            label.className = 'section dateGroup';
            label.setAttribute('aria-hidden', 'true');
            grid.append(label);
            sectionHeaders.set(i, label);
        }
        if (label.style.top !== section.top + 'px') label.style.top = section.top + 'px';
        if (label.textContent !== section.title) label.textContent = section.title;
    }
    for (const [i, label] of sectionHeaders) {
        if (visible.has(i)) continue;
        label.remove();
        sectionHeaders.delete(i);
    }
}

function layout() {
    const available = grid.clientWidth;
    const collection = isCollection();
    const linked = byID('linkSize').getAttribute('aria-pressed') === 'true';
    const aspect = square ? 1 : 1.5;
    const nextPhotoLayout = measureCards(available, byID('size').valueAsNumber, collection ? 2.12 : aspect, collection);
    const folderSlider = byID(linked ? 'size' : 'folderSize');
    const nextFolderLayout = collection ? nextPhotoLayout : measureFolders(available, folderSlider, aspect);
    folderCards.dataset.style = collection ? 'posters' : folderStyle;
    if (photoLayout.width !== nextPhotoLayout.width || folderLayout.width !== nextFolderLayout.width) {
        folderNavigationX = null;
    }
    photoLayout = nextPhotoLayout;
    folderLayout = nextFolderLayout;
    const folderRows = folded ? 0 : Math.ceil(model.folders / folderLayout.columns);
    const photoRows = Math.ceil((model.total - model.folders) / photoLayout.columns);
    const photoStart = byID('photoStart');
    const folderEnd = folderRows * folderLayout.row;
    photosY = folderEnd + (photoRows ? sectionHeight : 0);
    photoStart.hidden = collection || !photoRows;
    photoStart.style.top = folderEnd + 'px';
    photoStart.classList.toggle('afterFolders', folderRows > 0);
    if (!collection) sourceSections = [];
    const height = collection ? layoutSourceSections() : photosY + photoRows * photoLayout.row;
    grid.style.height = height + 'px';
    grid.classList.toggle('square', !collection && square);
    if (anchor >= 0 && anchor < model.total) {
        viewport.scrollTop = position(anchor).y + grid.offsetTop - anchorOffset;
        anchor = -1;
    }
    layoutDirty = false;
}

function position(index) {
    const section = sourceSections[sourceSectionAfter(index, 'end')];
    const folder = !section && index < model.folders;
    const local = section ? index - section.first : (folder ? index : index - model.folders);
    const geometry = folder ? folderLayout : photoLayout;
    return {
        x: (local % geometry.columns) * (geometry.width + gap),
        y: Math.floor(local / geometry.columns) * geometry.row + (section?.origin ?? (folder ? 0 : photosY)),
        geometry,
        section
    };
}

function indicesBetween(top, bottom, limit) {
    const indices = [];
    function append(count, offset, origin, {row, columns}) {
        if (!count || bottom <= origin) return;
        const start = Math.max(0, Math.floor((top - origin) / row));
        const end = Math.min(count, Math.ceil((bottom - origin) / row) * columns);
        for (let i = start * columns; i < end && indices.length < limit; i++) indices.push(i + offset);
    }
    if (isCollection()) {
        for (let i = sourceSectionAfter(top, 'bottom'); i < sourceSections.length && indices.length < limit; i++) {
            const {first, end, top: sectionTop, origin} = sourceSections[i];
            if (sectionTop >= bottom) break;
            append(end - first, first, origin, photoLayout);
        }
    } else {
        if (!folded) append(model.folders, 0, 0, folderLayout);
        append(model.total - model.folders, model.folders, photosY, photoLayout);
    }
    return indices;
}

function makeCard(index) {
    const card = document.createElement('div');
    card.className = 'card';
    card.id = 'card-' + index;
    card.dataset.i = index;
    card.setAttribute('role', 'option');
    card.setAttribute('aria-posinset', index + 1);
    const media = document.createElement('div');
    media.className = 'media';
    const icon = document.createElement('span');
    icon.className = 'folderIcon';
    icon.setAttribute('aria-hidden', 'true');
    const img = document.createElement('img');
    img.alt = ''; img.crossOrigin='anonymous';
    img.hidden = true;
    img.decoding = 'async';
    img.addEventListener('load', schedule);
    img.addEventListener('error', () => {
        img.hidden = true;
        icon.hidden = !isCollection() && !card.classList.contains('folder');
        schedule();
    });
    const markers = document.createElement('div');
    markers.className = 'markers';
    const progress = document.createElement('div');
    progress.className = 'progress';
    const fill = document.createElement('i');
    progress.append(fill);
    media.append(icon, img, markers, progress);
    const copy = document.createElement('div');
    copy.className = 'copy';
    const name = document.createElement('span');
    name.className = 'name';
    const detail = document.createElement('small');
    detail.className = 'detail';
    copy.append(name, detail);
    card.append(media, copy);
    (index < model.folders ? folderCards : photoCards).append(card);
    return {card, media, icon, img, markers, progress, fill, copy, name, detail};
}

function updateImage(view, src, hasIcon) {
    const {img, icon} = view;
    if (src !== view.src) {
        view.src = src;
        img.hidden = !src;
        if (src) img.src = src;
        else img.removeAttribute('src');
    }
    icon.hidden = !hasIcon || !img.hidden;
}

function updateCard(index, view) {
    const collection = isCollection();
    const item = items.get(index) ?? {};
    const folder = item.folder ?? index < model.folders;
    const selected = item.selected ?? index === model.selection;
    const {card, markers, progress, fill, name, detail} = view;
    card.classList.toggle('folder', folder);
    card.classList.toggle('dimmed', Boolean(item.dimmed));
    card.classList.toggle('selected', selected);
    card.classList.toggle('last', Boolean(item.last));
    card.setAttribute('aria-selected', String(selected));
    card.setAttribute('aria-setsize', model.total);
    const dateGroup = collection ? sourceSections[sourceSectionAfter(index, 'end')]?.title : '';
    const display = item.name || (collection ? 'Collection' : (folder ? 'Folder' : titleCase(itemName)));
    card.setAttribute('aria-label', [display, item.detail, dateGroup].filter(Boolean).join(', '));
    card.title = [item.name, item.detail].filter(Boolean).join(' · ');
    name.textContent = item.name ?? '';
    detail.textContent = item.detail ?? '';
    // A horizontal folder row still needs its identifying label when photo captions are off.
    name.hidden = !collection && !(folder && folderStyle !== 'posters') && !byID('captions').checked;
    detail.hidden = !collection && !byID('metadata').checked;
    updateImage(view, item.src, folder || collection);
    const labels = [
        item.last && ['Last viewed', 'last'],
        item.unseen && ['Unseen', 'unseen'],
        item.paired && ['Paired', 'paired'],
        (item.state || item.dimmed) && [item.state || 'Unavailable', item.dimmed ? 'warning' : 'state']
    ].filter(Boolean);
    const description = labels.map(([label]) => label).join(' · ');
    card.setAttribute('aria-description', description);
    if (description) card.title += ' · ' + description;
    const markersKey = JSON.stringify(labels);
    if (markersKey !== view.markersKey) {
        view.markersKey = markersKey;
        markers.replaceChildren(...labels.map(([label, kind]) => {
            const badge = document.createElement('span');
            badge.className = kind;
            badge.textContent = label;
            return badge;
        }));
    }
    fill.classList.toggle('complete', item.progress >= 1);
    progress.hidden = !(item.progress > 0);
    if (!progress.hidden) fill.style.width = clamp(item.progress, 0, 1) * 100 + '%';
}

function merge(updates) {
    for (const item of updates) {
        if (!wanted.has(item.i)) continue;
        // Range replies can repeat the entire flat card for a thumbnail change.
        const previous = items.get(item.i);
        let metadataChanged = !previous;
        if (previous) {
            for (const key of Object.keys(item)) {
                if (key !== 'src' && item[key] !== previous[key]) {
                    metadataChanged = true;
                    break;
                }
            }
            if (!metadataChanged && (!('src' in item) || item.src === previous.src)) continue;
        }
        const next = {...previous, ...item};
        items.set(item.i, next);
        const view = cards.get(item.i);
        if (!view) continue;
        if (metadataChanged) updateCard(item.i, view);
        else updateImage(view, next.src, isCollection() || (next.folder ?? item.i < model.folders));
    }
}

function requestRange() {
    if (inFlight || !queuedRange) return;
    const range = queuedRange;
    queuedRange = null;
    inFlight = true;
    void send(range).then(result => {
        if (result?.gen !== model.gen || result.seq !== range.seq) return;
        merge(result.items ?? []);
        if (result.stats) { stats = {...stats, ...result.stats}; updateStatus(); }
        schedule();
    }).catch(() => {}).finally(() => {
        inFlight = false;
        requestRange();
    });
}

function updateStats() {
    if (!byID('debug').checked) return;
    const report = window.pilot.report();
    const lines = [];
    for (const [key, value] of Object.entries({...report, ...stats}).slice(0, 30)) {
        const label = key.replace(/([a-z])([A-Z])/g, '$1 $2');
        lines.push(label + ' ' + (typeof value === 'object' ? JSON.stringify(value) : String(value)));
    }
    byID('stats').textContent = lines.join('  ·  ');
}

function render() {
    const started = performance.now();
    frameRequest = 0;
    if (layoutDirty) layout();
    const top = viewport.scrollTop;
    if (top !== lastTop) direction = Math.sign(top - lastTop);
    lastTop = top;
    const gridTop = grid.offsetTop;
    const relative = top - gridTop;
    const bottom = relative + viewport.clientHeight;
    const atEnd = top + viewport.clientHeight >= viewport.scrollHeight - 1;
    const visible = indicesBetween(relative, bottom, maxRange);
    const room = maxRange - visible.length;
    const visibleSet = new Set(visible);
    const marginHeight = Math.max(folderLayout.row, photoLayout.row, viewport.clientHeight / 2);
    const before = indicesBetween(relative - marginHeight * (direction < 0 ? 2 : 1), relative, maxRange)
        .filter(i => !visibleSet.has(i)).reverse();
    const after = indicesBetween(bottom, bottom + marginHeight * (direction > 0 ? 2 : 1), maxRange)
        .filter(i => !visibleSet.has(i));
    const margin = (direction > 0 ? after.concat(before) : before.concat(after)).slice(0, room);
    const indices = visible.concat(margin);
    wanted = new Set(indices);
    first = visible[0] ?? -1;
    const rangeWidth = Math.ceil(photoLayout.width);
    const coverWidth = Math.ceil(folderLayout.height ? folderLayout.media : folderLayout.width);
    const nextKey = [model.gen, rangeWidth, coverWidth, visible.join(',')].join('/');
    if (nextKey !== rangeKey && model.gen >= 0) {
        rangeKey = nextKey;
        queuedRange = {op: 'range', gen: model.gen, indices, visible: visible.length, width: rangeWidth, cover: coverWidth, seq: ++sequence,
            top, anchor: first, offset: first < 0 ? 0 : position(first).y + gridTop - top};
        requestRange();
    }
    renderDateHeaders(relative, bottom);
    const domRoom = Math.min(room, 2 * Math.max(folderLayout.columns, photoLayout.columns));
    const mounted = new Set(visible.concat(margin.slice(0, domRoom)));
    for (const [i, view] of cards) {
        if (mounted.has(i)) continue;
        view.img.removeAttribute("src");
        view.card.remove();
        cards.delete(i);
    }
    for (const i of items.keys()) if (!wanted.has(i)) items.delete(i);
    const focusedIndex = document.activeElement === viewport ? active : -1;
    for (const i of [...mounted].sort((a, b) => a - b)) {
        let view = cards.get(i);
        if (!view) {
            view = makeCard(i);
            cards.set(i, view);
        }
        const focused = i === focusedIndex;
        if (view.focused !== focused) {
            view.card.classList.toggle('active', focused);
            view.focused = focused;
        }
        // layout() replaces photoLayout even for folder-only and appearance changes.
        // Between layouts merge() applies card changes directly.
        if (view.layout === photoLayout) continue;
        view.layout = photoLayout;
        const {x, y, geometry} = position(i);
        view.card.style.transform = 'translate(' + x + 'px,' + y + 'px)';
        view.card.style.width = geometry.width + 'px';
        view.media.style.height = geometry.media + 'px';
        if (i < model.folders) {
            view.card.style.height = geometry.height ? geometry.height + 'px' : '';
            const container = geometry.height ? view.copy : view.media;
            if (view.progress.parentNode !== container) container.append(view.markers, view.progress);
        }
        view.card.classList.toggle('overlay-name', Boolean(geometry.overlay));
        view.card.classList.toggle('auto-name', captionMode === 'auto');
        if (geometry.overlay) view.name.style.top = Math.max(0,geometry.media - 21) + 'px';
        updateCard(i, view);
    }
    window.renderLab?.gridReady?.();
    if (renameEditor) placeRename();
    const descendant = cards.get(active)?.card.id ?? null;
    if (viewport.getAttribute('aria-activedescendant') !== descendant) {
        if (descendant) viewport.setAttribute('aria-activedescendant', descendant);
        else viewport.removeAttribute('aria-activedescendant');
    }
    const atPhotos = top > 0 && (relative >= photosY - 34 || atEnd);
    const jump = byID('jump');
    const label = atPhotos ? 'To folders ↑' : 'To ' + itemsName + ' ↓  ' + (model.total - model.folders);
    if (jump.textContent !== label) jump.textContent = label;
    if (jump.dataset.back !== String(atPhotos)) jump.dataset.back = String(atPhotos);
    frame = Math.round((performance.now() - started) * 100) / 100;
    const report = window.pilot.report();
    const key = [report.gen, report.dom, report.loaded, report.first].join('/');
    if (model.gen >= 0 && diagnosticsKey !== key) {
        diagnosticsKey = key;
        emit({op: 'stats', gen: report.gen, dom: report.dom, loaded: report.loaded, frame, first});
    }
    updateStats();
}

function moveBetweenSourceRows(index, direction) {
    const i = sourceSectionAfter(index, 'end');
    const section = sourceSections[i];
    if (!section) return clamp(index, 0, model.total - 1);
    const columns = photoLayout.columns;
    const local = index - section.first;
    const column = local % columns;
    const nextRow = section.first + (Math.floor(local / columns) + direction) * columns;
    if (nextRow >= section.first && nextRow < section.end) return Math.min(nextRow + column, section.end - 1);
    const next = sourceSections[i + direction];
    if (!next) return index;
    const nextStart = direction > 0 ? next.first : next.first + Math.floor((next.end - next.first - 1) / columns) * columns;
    return Math.min(nextStart + column, next.end - 1);
}

function moveBetweenFolderRows(index, direction) {
    const inFolders = index < model.folders;
    const start = inFolders ? 0 : model.folders;
    const end = inFolders ? model.folders : model.total;
    const origin = position(index);
    folderNavigationX ??= origin.x + origin.geometry.width / 2;

    let geometry = origin.geometry;
    let rowEnd = end;
    let rowStart = start + (Math.floor((index - start) / geometry.columns) + direction) * geometry.columns;
    if (rowStart >= end && inFolders && model.folders < model.total) {
        geometry = photoLayout;
        rowStart = model.folders;
        rowEnd = model.total;
    } else if (rowStart < start && !inFolders && !folded && model.folders) {
        geometry = folderLayout;
        rowStart = Math.floor((model.folders - 1) / geometry.columns) * geometry.columns;
        rowEnd = model.folders;
    } else if (rowStart < start || rowStart >= end) {
        return index;
    }

    // Keep the preferred horizontal position after a short final row or a change in card widths.
    const lastColumn = Math.min(rowEnd - rowStart, geometry.columns) - 1;
    const column = Math.round((folderNavigationX - geometry.width / 2) / (geometry.width + gap));
    return rowStart + clamp(column, 0, lastColumn);
}

function gridKeyboardDestination(index, key, start) {
    if (key === 'ArrowUp' || key === 'ArrowDown') {
        const direction = key === 'ArrowUp' ? -1 : 1;
        return isCollection() ? moveBetweenSourceRows(index, direction) : moveBetweenFolderRows(index, direction);
    }
    folderNavigationX = null;
    if (key === 'Home') return start;
    if (key === 'End') return model.total - 1;
    return clamp(index + (key === 'ArrowLeft' ? -1 : 1), start, model.total - 1);
}

let pendingGridMove = null, queuedGridMove = null;
// Matches the maximum validated by BrowserGridBridge.keyboardDestination.
const gridKeyboardBatch = 64;

function cancelGridMove() {
    pendingGridMove = queuedGridMove = null;
}

function applyGridMove(index, event) {
    active = index;
    const location = position(active);
    const y = location.y + grid.offsetTop;
    const rowHeight = location.geometry.row;
    if (y < viewport.scrollTop) viewport.scrollTop = y;
    else if (y + rowHeight > viewport.scrollTop + viewport.clientHeight) viewport.scrollTop = y + rowHeight - viewport.clientHeight;
    act('select', active, event, true);
    schedule();
}

function moveGridSelection(event) {
    if (pendingGridMove && event.key.startsWith('Arrow')) {
        queuedGridMove = event;
        return;
    }
    if (layoutDirty) layout();
    const start = folded ? model.folders : 0;
    const current = clamp(active >= start ? active : first, start, model.total - 1);
    const destination = gridKeyboardDestination(current, event.key, start);
    if (!model.keyboardAvailability || !event.key.startsWith('Arrow')) {
        cancelGridMove();
        applyGridMove(destination, event);
        return;
    }
    if (destination === current) return;
    if (items.get(destination)?.unavailable === false) {
        applyGridMove(destination, event);
        return;
    }

    const move = {gen: model.gen, place: model.place, folded, active, width: grid.clientWidth};
    pendingGridMove = move;
    const hasSameContext = () => !parked && !byID('fileView').hidden && document.activeElement === viewport
        && model.gen === move.gen && model.place === move.place && folded === move.folded;
    const isCurrent = () => pendingGridMove === move && hasSameContext()
        && active === move.active && grid.clientWidth === move.width && !layoutDirty;
    async function lookup() {
        let next = destination, previous = current;
        while (next !== previous && isCurrent()) {
            const indices = [];
            while (next !== previous && indices.length < gridKeyboardBatch) {
                indices.push(next);
                previous = next;
                next = gridKeyboardDestination(previous, event.key, start);
            }
            const result = await send({op: 'keyboardDestination', gen: move.gen, place: move.place, indices});
            if (!isCurrent()) return;
            if (indices.includes(result?.i)) {
                applyGridMove(result.i, event);
                return;
            }
            if (result?.i !== -1) return;
        }
    }
    void lookup().catch(() => {}).finally(() => {
        if (pendingGridMove !== move) return;
        const queued = queuedGridMove;
        cancelGridMove();
        if (queued && hasSameContext()) moveGridSelection(queued);
    });
}

function relayout(keepPlace) {
    if (keepPlace && first >= 0) {
        anchor = first;
        anchorOffset = position(first).y + grid.offsetTop - viewport.scrollTop;
    }
    layoutDirty = true;
    schedule();
}

let renameEditor = null;
function closeRename(restoreFocus = false) {
    if (!renameEditor) return;
    const {box, token, gen, input} = renameEditor;
    renameEditor = null;
    const focused = document.activeElement === input;
    box.remove();
    if (!input.readOnly) emit({op:'finishRename', token, gen});
    if (restoreFocus && focused) viewport.focus({preventScroll:true});
}
function placeRename() {
    if (!renameEditor) return;
    const {box, i} = renameEditor;
    const card = cards.get(i);
    if (!card) return closeRename(true);
    const frame = card.card.getBoundingClientRect();
    const area = viewport.getBoundingClientRect();
    if (frame.bottom <= area.top || frame.top >= area.bottom) return closeRename(true);
    const label = card.name.getBoundingClientRect();
    const width = Math.min(Math.max(200, frame.width + 6), area.width - 12);
    box.style.width = width + 'px';
    box.style.left = clamp(frame.left - 3, area.left + 6, area.right - width - 6) + 'px';
    box.style.top = clamp(label.height ? label.top - 6 : frame.bottom - 34,
        area.top + 2, area.bottom - box.offsetHeight - 3) + 'px';
}
function beginRename(request) {
    const {gen, token, i, name, length} = request;
    if (parked || model.gen !== gen || i < 0 || i >= model.total || (folded && i < model.folders)) return;
    closeRename();
    if (!cards.has(i)) { window.pilot.reveal(i); render(); }
    const card = cards.get(i);
    if (!card) return;
    card.card.scrollIntoView({block:'nearest',behavior:'instant'});
    const box = document.createElement('div'), input = document.createElement('input');
    const error = document.createElement('div');
    box.id = 'renameBox';
    input.setAttribute('aria-label','Rename');
    input.setAttribute('aria-describedby','renameError');
    input.spellcheck = false;
    input.autocomplete = 'off';
    input.value = name;
    error.id = 'renameError';
    error.setAttribute('role','alert');
    box.append(input, error);
    document.body.append(box);
    renameEditor = {box, input, error, token, gen, i};
    input.addEventListener('keydown', event => {
        event.stopPropagation();
        if (event.isComposing || input.readOnly) return;
        if (event.key === 'Escape') { event.preventDefault(); closeRename(true); }
        if (event.key !== 'Enter' || event.repeat) return;
        event.preventDefault();
        if (input.value === name) return closeRename(true);
        input.readOnly = true;
        emit({op:'finishRename', token, gen, name:input.value});
    });
    input.addEventListener('blur', () => {
        if (renameEditor?.input === input) closeRename();
    });
    placeRename();
    input.focus({preventScroll:true});
    input.setSelectionRange(0,length);
}
function endRename(result) {
    if (!renameEditor || renameEditor.token !== result.token) return;
    if (!result.error) return closeRename(true);
    renameEditor.input.readOnly = false;
    renameEditor.error.textContent = result.error;
    placeRename();
}

function act(op, i, event, keyboard = false) {
    if (model.gen < 0 || i < 0 || i >= model.total) return;
    emit({op, gen: model.gen, i, cmd: Boolean(event.metaKey), shift: Boolean(event.shiftKey),
        place: model.place, keyboard});
}

function activate(i) {
    cancelGridMove();
    folderNavigationX = null;
    active = i;
    viewport.focus({preventScroll: true});
    reportGridFocus();
    schedule();
}

viewport.addEventListener('click', event => {
    const card = event.target.closest('.card');
    if (!card || event.ctrlKey || event.detail > 1) return;
    const i = Number(card.dataset.i);
    viewport.classList.add('pointer-focus');
    activate(i);
    act('select', i, event);
});
viewport.addEventListener('dblclick', event => {
    const card = event.target.closest('.card');
    if (!card || event.ctrlKey) return;
    if (model.multiple === false && (event.metaKey || event.shiftKey)) return;
    act(event.metaKey ? 'newTab' : 'open', Number(card.dataset.i), event);
});
viewport.addEventListener('auxclick', event => {
    const card = event.target.closest('.card');
    if (event.button !== 1 || !card) return;
    event.preventDefault();
    act('newTab', Number(card.dataset.i), event);
});
function isGridArrow(key) {
    return ['ArrowLeft','ArrowRight','ArrowUp','ArrowDown'].includes(key);
}

document.addEventListener('keydown', event => {
    if (event.defaultPrevented || event.isComposing) return;
    const routesArrow = isGridArrow(event.key) && (event.target.type === 'checkbox' ||
        (event.target.type === 'range' && event.metaKey && ['ArrowUp','ArrowDown'].includes(event.key)));
    const editing = (event.target instanceof HTMLInputElement && !routesArrow) || event.target instanceof HTMLTextAreaElement ||
        event.target instanceof HTMLSelectElement || event.target.isContentEditable;
    if (!editing && document.activeElement === viewport && !event.ctrlKey && !byID('fileView').hidden) {
        if (model.options && event.altKey && !event.metaKey && !event.shiftKey && ['KeyT','KeyN'].includes(event.code)) {
            event.preventDefault();
            if (!event.repeat) {
                if (event.code === 'KeyT') byID(square ? 'fit' : 'square').click();
                else changeOption('names', {auto:'off',off:'photo',photo:'below',below:'auto'}[captionMode]);
            }
            return;
        }
        const base = {gen:model.gen, place:model.place};
        if (event.key === 'ContextMenu' || (event.shiftKey && event.key === 'F10')) {
            event.preventDefault();
            const card = cards.get(active)?.card;
            if (event.repeat || !card) return;
            const rect = card.getBoundingClientRect();
            const bounds = viewport.getBoundingClientRect();
            const top = Math.max(bounds.top, rect.top);
            const bottom = Math.min(bounds.bottom, rect.bottom);
            if (top < bottom) emit({...base, op:'context', keyboard:true, i:active,
                x:rect.left + rect.width / 2, y:(top + bottom) / 2});
            return;
        }
        if (event.altKey && !event.metaKey && !event.shiftKey && /^Digit[123]$/.test(event.code)) {
            event.preventDefault();
            if (!event.repeat) emit({...base, op:'sortShortcut', index:Number(event.code.slice(-1)) - 1});
            return;
        }
        if (event.metaKey && !event.altKey && !event.shiftKey && ['BracketLeft','BracketRight'].includes(event.code)) {
            event.preventDefault();
            if (!event.repeat) emit({...base, op:'history', back:event.code === 'BracketLeft'});
            return;
        }
        if (!event.altKey && !event.metaKey && Array.from(event.key).length === 1 && ![' ','/','?'].includes(event.key)) {
            event.preventDefault();
            if (!event.repeat) emit({...base, op:'typeName', key:event.key, folded,
                overview:!event.shiftKey && (event.code === 'KeyT' || event.key.toLowerCase() === 't')});
            return;
        }
    }
    if (!byID('fileView').hidden && !editing && !event.shiftKey && !event.altKey && !event.ctrlKey) {
        const op = event.metaKey ? (event.key === 'ArrowUp' ? 'up' : event.key === 'ArrowDown' ? 'down' : '')
            : (event.code === 'KeyT' || event.key.toLowerCase() === 't' ? 'overview' : '');
        if (op) {
            event.preventDefault();
            if (!event.repeat) emit({op, gen:model.gen, place:model.place});
            return;
        }
    }
    if (!editing && !event.metaKey && !event.ctrlKey && !event.altKey && ['/', '?'].includes(event.key)
        && (!event.shiftKey || globalSearch !== undefined)) {
        event.preventDefault();
        focusSearch(event.shiftKey);
        return;
    }
    if (event.key === 'Escape' && (event.metaKey || event.ctrlKey || event.altKey || event.shiftKey)) return;
    if (event.key === 'Escape' && event.repeat) {
        event.preventDefault();
        return;
    }
    if (event.key === 'Escape' && sideSearching && side.contains(document.activeElement)) {
        event.preventDefault();
        exitSideSearch();
        return;
    }
    if (event.key === 'Escape' && sidePeeking) {
        event.preventDefault();
        stopPeek();
        return;
    }
    if (byID('fileView').hidden || editing) return;
    if (event.key === 'Escape') {
        event.preventDefault();
        if (sidePathExpanded) {
            sidePathExpanded = false;
            paintSideBranch();
            byID('sidePath').focus({preventScroll:true});
        } else if (byID('debug').checked) byID('debug').click();
        else viewport.focus({preventScroll:true});
        return;
    }
    if (event.metaKey && event.key.toLowerCase() === 'f') {
        event.preventDefault();
        emit({op:'filter', gen:model.gen});
        return;
    }
    // A toolbar button or empty space may still own DOM focus after a click.
    // Keep the tree, resize handle and editors local. The first arrow also moves.
    if (!event.metaKey && !event.altKey && !event.ctrlKey && isGridArrow(event.key) &&
        document.activeElement !== viewport && !sidePane.contains(document.activeElement) &&
        document.activeElement !== sideGrip && !parked && model.total) {
        viewport.focus({preventScroll:true});
    }
    if (document.activeElement !== viewport || !model.total || event.altKey || event.ctrlKey) return;
    if (event.key === 'F2' && !event.metaKey && !event.shiftKey) {
        event.preventDefault();
        if (!event.repeat) emit({op:'rename', gen:model.gen, place:model.place});
        return;
    }
    const start = folded ? model.folders : 0;
    const current = clamp(active >= start ? active : first, start, model.total - 1);
    if (event.key === 'Enter' || event.key === ' ') {
        cancelGridMove();
        event.preventDefault();
        act(event.key === ' ' ? 'select' : event.metaKey ? 'newTab' : 'open', current, event, true);
        return;
    }
    if (event.metaKey || !['ArrowLeft', 'ArrowRight', 'ArrowUp', 'ArrowDown', 'Home', 'End'].includes(event.key)) return;
    event.preventDefault();
    viewport.classList.remove('pointer-focus');
    moveGridSelection(event);
});
viewport.addEventListener('scroll', () => {
    scheduleScroll();
    if (!('onscrollend' in viewport)) {
        clearTimeout(gridScrollTimer);
        gridScrollTimer = setTimeout(reportGridScroll, 110);
    }
}, {passive: true});
viewport.addEventListener('scrollend', reportGridScroll);
viewport.addEventListener('focus', schedule);
viewport.addEventListener('blur', () => {
    cancelGridMove();
    viewport.classList.remove('pointer-focus');
    schedule();
});
let lastViewportWidth = 0;
new ResizeObserver(([entry]) => {
    const nextWidth = entry.contentRect.width;
    const widthChanged = lastViewportWidth > 0 && Math.abs(nextWidth - lastViewportWidth) >= 1;
    lastViewportWidth = nextWidth;
    relayout(widthChanged && viewport.scrollTop > 0);
}).observe(viewport);
let adjustingSize = false;
function saveSizes() {
    adjustingSize = false;
    emit({op:'size', surface:'grid', place:model.place, value:byID('size').valueAsNumber,
          linked:byID('linkSize').getAttribute('aria-pressed') === 'true',
          folder:byID('folderSize').dataset.edited ? byID('folderSize').valueAsNumber : 0});
}
// Match the AppKit grid's one-column steps and signed travel thresholds.
let gridWheelTravel = 0, gridPinchTravel = 0, gridPinchScale = null;
const gridPinchStep = 0.15;
function resetGridResize() {
    cancelZoomGestures();
    gridWheelTravel = 0;
    gridPinchTravel = 0;
    gridPinchScale = null;
}
function canResizeGrid() {
    return model.gen >= 0 && !parked && !document.hidden && !byID('fileView').hidden;
}
function stepGridSize(steps) {
    if (!steps || adjustingSize) return;
    const slider = byID('size');
    const before = slider.valueAsNumber;
    const min = Number(slider.min), max = Number(slider.max);
    const available = grid.clientWidth;
    if (available <= 0) return;
    let size = before;
    const larger = steps > 0;
    for (let remaining = Math.abs(steps); remaining > 0; remaining--) {
        const columns = Math.max(1, Math.floor((available + gap) / (size + gap)));
        const nextColumns = columns + (larger ? -1 : 1);
        // An integer slider must stay on the fitting side of a column boundary.
        const target = nextColumns < 1 ? max : Math.floor((available + gap) / nextColumns - gap);
        const next = clamp(target, min, max);
        if (next === size) break;
        size = next;
    }
    if (size === before) return;
    slider.value = size;
    relayout(true);
    saveSizes();
}
function wholeGridSteps(travel, threshold) {
    return Math.sign(travel) * Math.floor(Math.abs(travel) / threshold + 1e-9);
}
function installZoomGestures(viewport, api) {
    // WheelEvent has no phase. A single idle timer closes a burst after its last event.
    const wheelIdle = 160;
    const passive = {passive: false};
    let pinch = null;
    let wheel = null;
    let wheelTimer;

    function hit(event) {
        const card = event.target?.closest?.('.card[data-i]');
        const index = Number(card?.dataset.i);
        return Number.isInteger(index) && index >= 0
            ? [index, card.classList.contains('folder') ? 'folder' : 'photo']
            : [-1, 'background'];
    }

    function finishWheel(cancelled) {
        clearTimeout(wheelTimer);
        const owner = wheel;
        wheel = null;
        if (owner === 'zoom') api.end(cancelled);
    }

    function renewWheel() {
        clearTimeout(wheelTimer);
        wheelTimer = setTimeout(() => finishWheel(false), wheelIdle);
    }

    function finishPinch(cancelled) {
        const owner = pinch;
        pinch = null;
        gridPinchScale = null;
        gridPinchTravel = 0;
        if (owner === 'zoom') api.end(cancelled);
    }

    viewport.addEventListener('wheel', event => {
        if (event.defaultPrevented || !canResizeGrid()) return;
        if (pinch) {
            event.preventDefault();
            return;
        }
        // Read the unit first. DOM deltas have the opposite sign from AppKit's.
        const unit = event.deltaMode;
        const delta = -event.deltaY;
        if (!wheel) {
            if (event.metaKey) {
                wheel = 'grid';
            } else if (event.altKey && api.enabled() && Number.isFinite(delta) && delta !== 0) {
                wheel = 'zoom';
                api.begin(...hit(event));
            } else {
                return;
            }
        }
        if (wheel === 'grid' && !event.metaKey && !event.altKey) return;
        event.preventDefault();
        renewWheel();
        if (!Number.isFinite(delta) || delta === 0) return;
        if (wheel === 'zoom') {
            api.change(delta / (unit === 0 ? 100 : unit === 1 ? 3 : 1));
        } else if (wheel === 'grid' && event.metaKey) {
            gridWheelTravel += delta / (unit === 0 ? 40 : 1);
            const steps = wholeGridSteps(gridWheelTravel, 1);
            gridWheelTravel -= steps;
            stepGridSize(steps);
        }
    }, passive);

    viewport.addEventListener('gesturestart', event => {
        if (event.defaultPrevented || !canResizeGrid()) return;
        event.preventDefault();
        if (pinch) finishPinch(true);
        if (wheel) {
            pinch = 'suppressed';
            return;
        }
        const [index, kind] = hit(event);
        pinch = index >= 0 && api.enabled() ? 'zoom' : 'grid';
        gridPinchTravel = 0;
        gridPinchScale = 1;
        if (pinch === 'zoom') api.begin(index, kind);
    }, passive);

    viewport.addEventListener('gesturechange', event => {
        if (event.defaultPrevented || !pinch || !canResizeGrid()) return;
        event.preventDefault();
        if (pinch === 'suppressed' || !(event.scale > 0) || !Number.isFinite(event.scale)) return;
        if (pinch === 'zoom') {
            // WebKit exposes cumulative scale. Differences keep travel independent of event rate.
            const delta = (event.scale - gridPinchScale) / 0.4;
            gridPinchScale = event.scale;
            if (delta) api.change(delta);
            return;
        }
        gridPinchTravel += (event.scale - gridPinchScale) / gridPinchScale;
        gridPinchScale = event.scale;
        const steps = wholeGridSteps(gridPinchTravel, gridPinchStep);
        gridPinchTravel -= steps * gridPinchStep;
        stepGridSize(steps);
    }, passive);

    function endPinch(event, cancelled) {
        if (!pinch) return;
        event.preventDefault();
        finishPinch(cancelled);
    }
    viewport.addEventListener('gestureend', event => endPinch(event, false), passive);
    viewport.addEventListener('gesturecancel', event => endPinch(event, true), passive);

    document.addEventListener('keydown', event => {
        if (event.key !== 'Escape' || (pinch !== 'zoom' && wheel !== 'zoom')) return;
        event.preventDefault();
        event.stopImmediatePropagation();
        // Keep ownership through the rest of the physical gesture so Escape cannot restart it.
        if (pinch === 'zoom') {
            pinch = 'suppressed';
        } else {
            wheel = 'suppressed';
        }
        api.end(true);
    }, true);

    return function cancelZoomGestures() {
        finishPinch(true);
        finishWheel(true);
    };
}

const zoomAPI = {enabled:()=>false};
const cancelZoomGestures = installZoomGestures(viewport, zoomAPI);
window.addEventListener('blur', resetGridResize);
document.addEventListener('visibilitychange', resetGridResize);
function syncSizes(sizes) {
    if (!sizes || adjustingSize) return;
    const link = byID('linkSize'), folder = byID('folderSize');
    if (sizes.folder) folder.dataset.edited = 'true';
    const changed = byID('size').valueAsNumber !== sizes.photo ||
        link.getAttribute('aria-pressed') !== String(sizes.linked) ||
        (sizes.folder && sizes.folder !== folder.valueAsNumber);
    if (!changed) return;
    byID('size').value = sizes.photo;
    link.setAttribute('aria-pressed',String(sizes.linked));
    byID('folderSizeControl').hidden = sizes.linked;
    if (sizes.folder) { folder.value = sizes.folder; folder.dataset.edited = 'true'; }
    relayout(true);
}
for (const id of ['size','folderSize']) byID(id).addEventListener('change',saveSizes);
byID('size').addEventListener('input', () => { adjustingSize = true; relayout(true); });
byID('linkSize').addEventListener('click', event => {
    const button = event.currentTarget;
    const linked = button.getAttribute('aria-pressed') === 'true';
    const slider = byID('folderSize');
    if (linked && !slider.dataset.edited) slider.value = byID('size').value;
    button.setAttribute('aria-pressed', String(!linked));
    byID('folderSizeControl').hidden = !linked;
    if (linked) slider.dataset.edited = 'true';
    saveSizes();
    relayout(true);
});
byID('folderSize').addEventListener('input', event => {
    event.currentTarget.dataset.edited = 'true';
    adjustingSize = true;
    relayout(true);
});
byID('metadata').addEventListener('change', () => {
    changeOption('metadata', byID('metadata').checked);
    relayout(true);
});
byID('captions').addEventListener('change', () => {
    captionMode = byID('captions').checked ? enabledNames : 'off';
    changeOption('names',captionMode);
    relayout(true);
});
for (const id of ['fit', 'square']) byID(id).addEventListener('click', () => {
    square = id === 'square';
    changeOption('style',square ? 'square' : 'aspect');
    byID('fit').setAttribute('aria-pressed', String(!square));
    byID('square').setAttribute('aria-pressed', String(square));
    relayout(true);
});
byID('debug').addEventListener('change', () => {
    byID('stats').hidden = !byID('debug').checked;
    byID('cacheStatus').setAttribute('aria-pressed',String(byID('debug').checked));
    schedule();
});
function reportFold() {
    emit({op:'folderSection', gen:model.gen, place:model.place, folded});
}
byID('fold').addEventListener('click', () => {
    cancelGridMove();
    if (!folded) folderY = viewport.scrollTop;
    folderNavigationX = null;
    folded = !folded;
    reportFold();
    updateHeader();
    layout();
    viewport.scrollTop = folded ? 0 : folderY;
    schedule();
});
byID('jump').addEventListener('click', () => {
    viewport.scrollTop = byID('jump').dataset.back === 'true' ? 0 : photosY - 32 + grid.offsetTop;
    scheduleScroll();
});

byID('cacheStatus').addEventListener('click', () => byID('debug').click());
function updateStatus() {
    const count = stats.selectedCount ?? model.selectedCount ?? 0;
    byID('selectionStatus').textContent = count ? count + ' of ' + model.total + ' selected' : model.total + (model.total === 1 ? ' item' : ' items');
    byID('cacheStatus').textContent = stats.cached ? 'Cache ' + stats.cached + ' · ' + stats.jpegKB + ' KB' : '';
}
function updateHeader() {
    byID('volume').textContent = model.volume || '';
    updateStatus();
    const collection = isCollection();
    const photos = model.total - model.folders;
    const fileView = byID('fileView');
    fileView.classList.toggle('sourceGrid', collection);
    const sort = byID('sort');
    const allowedSorts = model.sortKeys ?? ['name', 'date', 'size'];
    for (const button of sort.querySelectorAll('button')) button.hidden = !allowedSorts.includes(button.dataset.sort);
    sort.hidden = allowedSorts.length === 0;
    byID('favorite').hidden = collection;
    byID('inspector').hidden = collection;
    byID('title').textContent = model.title;
    byID('title').title = model.title;
    byID('counts').textContent = collection
        ? photos + ' ' + (model.sourceNoun || 'collection') + (photos === 1 ? '' : 's')
        : [
            model.folders ? model.folders + (model.folders === 1 ? ' folder' : ' folders') : '',
            photos ? photos + ' ' + (photos === 1 ? itemName : itemsName) : ''
        ].filter(Boolean).join(' · ');
    const phase = model.phase || '';
    const status = model.failureReason || (model.waiting ? 'Loading…' :
        ['ready', 'stamped', 'complete'].includes(phase.toLowerCase()) ? '' : phase);
    byID('phase').textContent = status;
    byID('foldersBar').hidden = !model.folders;
    byID('folderCount').textContent = model.folders;
    byID('photoCount').textContent = photos;
    byID('fold').disabled = !photos;
    byID('fold').setAttribute('aria-expanded', String(!folded));
    byID('chevron').replaceChildren(icon(folded ? 'right' : 'down'));
    byID('jump').hidden = folded || !photos;
    byID('empty').hidden = Boolean(model.total) || !model.title;
    byID('empty').textContent = model.failureReason || (model.waiting ? status : model.emptyHint || status || 'No files');
}

document.addEventListener('dblclick', event => {
    if (event.button || event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return;
    if (!event.target.closest('#fileView > header') ||
        event.target.closest('button, input, label, select, a, [role="button"], [contenteditable]')) return;
    event.preventDefault();
    emit({op:'zoomWindow', gen:model.gen});
});
byID('favorite').onclick=()=>emit({op:'favorite',gen:model.gen});
byID('inspector').onclick=()=>emit({op:'inspector',gen:model.gen});
byID('sort').onclick=e=>{ if(e.target.dataset.sort) emit({op:'sort',key:e.target.dataset.sort,gen:model.gen}); };
document.addEventListener('contextmenu', event=>{
    if (event.target.closest('#fileView > header')) {
        event.preventDefault();
        emit({op:'toolbarStyle',x:event.clientX,y:event.clientY});
        return;
    }
    const row=event.target.closest('[data-side-index]');
    const card=event.target.closest('[data-i]');
    if(!row&&!card)return;
    event.preventDefault();
    const pt={x:event.clientX,y:event.clientY};
    if (row) {
        const i = Number(row.dataset.sideIndex);
        if (!pendingSideSearch && sideRows.has(i)) sideEmit('context', {i, ...pt});
    } else emit({op:'context',gen:model.gen,i:Number(card.dataset.i),...pt});
});
function sourceLabel(surface) {
    const button = byID('sideSources');
    if (button.dataset.surface === surface) return;
    button.dataset.surface = surface;
    const [glyph, name] = ({start:['home','Start'],recent:['recent','Recent'],favorites:['favorite','Favorites'],sessions:['sessions','Sessions'],places:['folder','Places'],photos:['source','Photos']})[surface] ?? ['folder','Files'];
    button.replaceChildren(icon(glyph),name,icon('down'));
}
window.pilot = {
    toolbarStyle(style) {
        if (style !== 'A' && style !== 'B') return;
        const fileView = byID('fileView');
        if (fileView.dataset.toolbarStyle !== style) fileView.dataset.toolbarStyle = style;
    },
    beginRename, endRename,
    typedSelection({gen,i}) {
        if (model.gen !== gen || document.activeElement !== viewport || (folded && i < model.folders)) return;
        cancelGridMove();
        active = i;
        folderNavigationX = null;
        viewport.classList.remove('pointer-focus');
        if (cards.has(i)) cards.get(i).card.scrollIntoView({block:'nearest'});
        else window.pilot.reveal(i);
        schedule();
    },
    start(value) {
        if (!window.startUI || !byID('startPage')) return;
        resetGridResize();
        closeRename();
        parked = false;
        sourceLabel('start');
        window.startUI.show(value);
        void byID('startPage').offsetHeight;
        showSide();
    },
    startImage(value) { window.startUI?.image(value); },
    appearance(value) {
        gridOptions(value.options);
        syncSizes(value.sizes);
        byID('favorite').setAttribute('aria-pressed',String(value.favorite));
        byID('favorite').textContent=value.favorite?'★':'☆';
        byID('inspector').setAttribute('aria-pressed',String(value.inspector));
        for(const b of byID('sort').querySelectorAll('button')){
            const chosen=b.dataset.sort===value.sort;
            b.setAttribute('aria-pressed',String(chosen));
            b.textContent=({name:'Name',date:'Date',size:'Size'})[b.dataset.sort]+(chosen?(value.ascending?' ↑':' ↓'):'');
        }
    },
    sidebar,
    focusSearch,
    navigateGrid({key, shiftKey, place}) {
        if (parked || byID('fileView').hidden || place !== model.place || !isGridArrow(key)) return;
        viewport.focus({preventScroll:true});
        reportGridFocus();
        if (!model.total || document.activeElement !== viewport) return;
        viewport.classList.remove('pointer-focus');
        moveGridSelection({key, shiftKey});
    },
    focusGrid() { viewport.focus({preventScroll: true}); reportGridFocus(); },
    park({gen, retain}) {
        endFavoriteDrag();
        resetGridResize();
        cancelGridMove();
        closeRename();
        finishSideDrag();
        model.gen = gen;
        parked = true;
        if (sideFrame > 0) cancelAnimationFrame(sideFrame);
        sideFrame = 0;
        if (frameRequest > 0) cancelAnimationFrame(frameRequest);
        frameRequest = 0;
        queuedRange = null;
        if (retain) return;
        window.startUI?.clear();
        wanted.clear();
        items.clear();
        for (const view of cards.values()) {
            view.img.removeAttribute('src');
            view.card.remove();
        }
        cards.clear();
        rangeKey = '';
    },
    reset(next) {
        if (next.gen < model.gen) return;
        if (next.place !== model.place) resetGridResize();
        if (renameEditor && next.gen !== renameEditor.gen) closeRename(true);
        sourceLabel(next.surface ?? 'folder');
        if (window.startUI) window.startUI.hide();
        else byID('fileView').hidden = false;
        gridOptions(next.options);
        syncSizes(next.sizes);
        if (parked) { parked = false; showSide(); }
        const changed = next.changed || next.title !== model.title;
        const newGeneration = next.gen !== model.gen;
        const changedLayout = next.total !== model.total || next.folders !== model.folders;
        if (changed) {
            folderNavigationX = null;
            folded = false;
            folderY = 0;
            viewport.scrollTop = 0;
            direction = 1;
        }
        if (typeof next.folded === 'boolean') folded = next.folded;
        if (changed || next.restore) {
            anchor = next.anchor ?? -1;
            anchorOffset = Number(next.offset) || 0;
            if (folded && anchor >= 0 && anchor < next.folders) folded = false;
        }
        if (newGeneration) rangeKey = "";
        if (!next.retain && (newGeneration || changedLayout)) {
            wanted.clear();
            items.clear();
            for (const view of cards.values()) { view.img.removeAttribute("src"); view.card.remove(); }
            cards.clear();
            queuedRange = null;
            rangeKey = '';
            stats = {};
        }
        if (folded && next.total === next.folders) folded = false;
        if (changed || newGeneration || next.selection !== model.selection) active = next.selection ?? -1;
        model = next;
        if (next.folded === true && !folded) reportFold();
        reportGridFocus();
        stats.selectedCount = next.selectedCount;
        updateHeader();
        relayout(false);
    },
    volume(text) { model.volume = text; byID('volume').textContent = text; },
    patch(update) {
        if (update.gen !== model.gen) return;
        merge(update.items ?? []);
        if (update.stats) stats = {...stats, ...update.stats};
        updateStatus();
        schedule();
    },
    reveal(index, offset = 0) {
        if (index < 0 || index >= model.total) return;
        if (folded && index < model.folders) {
            folded = false;
            reportFold();
            updateHeader();
        }
        anchor = index;
        anchorOffset = Number(offset) || 0;
        relayout(false);
        if (layoutDirty) layout();
    },
    scrollTo(fraction) {
        if (layoutDirty) layout();
        viewport.scrollTop = clamp(Number(fraction) || 0, 0, 1) * (viewport.scrollHeight - viewport.clientHeight);
        scheduleScroll();
    },
    report() {
        let loaded = 0;
        for (const {img} of cards.values()) if (!img.hidden && img.complete && img.naturalWidth) loaded++;
        return {dom: cards.size, loaded, first, frame, top: viewport.scrollTop, total: model.total, gen: model.gen};
    }
};
