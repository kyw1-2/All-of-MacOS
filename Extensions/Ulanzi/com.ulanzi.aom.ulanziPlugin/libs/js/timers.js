/* global USDTimerWorker */

// Timers that keep running while the property inspector is in the
// background (they live in a worker). 7.27: the worker gets its own copy of
// the default interval (it used to read USDDefaultTimeouts, which does not
// exist inside the worker, so every setInterval threw a ReferenceError), and
// the message handler is installed once instead of on every timer.

const USDDefaultTimeouts = Object.freeze({
    timeout: 0,
    interval: 10
});

const USDTimerWorkerURL = URL.createObjectURL(new Blob(
    [`const DEFAULT_INTERVAL = ${USDDefaultTimeouts.interval};\n(${timerFn.toString()})();`],
    {type: 'text/javascript'}
));
let USDTimerWorker = new Worker(USDTimerWorkerURL);
URL.revokeObjectURL(USDTimerWorkerURL);
USDTimerWorker.timerId = 1;
USDTimerWorker.timers = Object.create(null);

USDTimerWorker.onmessage = (e) => {
    const entry = USDTimerWorker.timers[e.data.id];
    if(!entry) return;
    if(e.data.type === 'clearTimer') {
        delete USDTimerWorker.timers[e.data.id];
    } else if(typeof entry.callback === 'function') {
        entry.callback(...entry.params);
    }
};

function _setTimer(callback, delay, type, params) {
    const id = USDTimerWorker.timerId++;
    USDTimerWorker.timers[id] = {callback, params};
    USDTimerWorker.postMessage({type, id, delay: Math.max(0, Number(delay) || 0)});
    return id;
}

function _setTimeoutUSD(...args) {
    let [callback, delay = 0, ...params] = [...args];
    return _setTimer(callback, delay, 'setTimeout', params);
}

function _setIntervalUSD(...args) {
    let [callback, delay = 0, ...params] = [...args];
    return _setTimer(callback, delay, 'setInterval', params);
}

function _clearTimeoutUSD(id) {
    USDTimerWorker.postMessage({type: 'clearTimeout', id}); // clearInterval is the same thing
    delete USDTimerWorker.timers[id];
}

window.setTimeout = _setTimeoutUSD;
window.setInterval = _setIntervalUSD;
window.clearTimeout = _clearTimeoutUSD; // timeout and interval share the same timer pool
window.clearInterval = _clearTimeoutUSD;

// Runs inside the worker (DEFAULT_INTERVAL is defined there by the blob).
function timerFn() {
    const timers = Object.create(null);
    const supportedCommands = ['setTimeout', 'setInterval', 'clearTimeout', 'clearInterval'];

    function clearTimerAndRemove(id) {
        if(timers[id] !== undefined) {
            clearTimeout(timers[id]);
            clearInterval(timers[id]);
            delete timers[id];
            postMessage({type: 'clearTimer', id: id});
        }
    }

    onmessage = function(e) {
        const {type, id} = e.data;
        // A known id is removed first: this also is clearTimeout and clearInterval.
        if(supportedCommands.includes(type) && timers[id] !== undefined) clearTimerAndRemove(id);
        const delay = Math.max(0, Number(e.data.delay) || 0);
        if(type === 'setTimeout') {
            timers[id] = setTimeout(() => {
                postMessage({id: id});
                clearTimerAndRemove(id);
            }, delay);
        } else if(type === 'setInterval') {
            timers[id] = setInterval(() => {
                postMessage({id: id});
            }, delay || DEFAULT_INTERVAL);
        }
    };
}
