class ULANZIEventEmitter {
    constructor (id, debug = false) {

        const eventList = new Map();
        const ALLEVENTS = "*";

        // 7.27: the parts between * are escaped (a "." matched any character),
        // each pattern is compiled once, and a match is published whatever the
        // payload is (0, "" and false used to be treated as "only asking").
        const wildcards = new Map();
        const compile = (pattern) => {
            let expression = wildcards.get(pattern);
            if(!expression) {
                const escaped = pattern.split(/\*+/).map((part) => part.replace(/[.+?^${}()|[\]\\]/g, '\\$&')).join('.*');
                expression = new RegExp(`^${escaped}$`);
                wildcards.set(pattern, expression);
            }
            return expression;
        };

        eventList.hasWildcard = function(name, publish, data) {
            for(const [key, value] of this) {
                if(key !== ALLEVENTS && key.includes(ALLEVENTS) && compile(key).test(name)) {
                    if(publish) value.pub(data, name);
                    else return true;
                }
            }
            return false;
        };

        this.on = (name, fn) => {
            if(!eventList.has(name)) eventList.set(name, ULANZIEventEmitter.pubSub());
            return eventList.get(name).sub(fn);
        };

        this.has = name => eventList.has(name);
        this.hasMatch = name => eventList.has(name) || eventList.hasWildcard(name, false);
        this.emit = (name, data) => {
            eventList.has(name) && eventList.get(name).pub(data, name);
            eventList.has(ALLEVENTS) && eventList.get(ALLEVENTS).pub(data, name);
            eventList.hasWildcard(name, true, data);
        };

        return this;
    }

    static pubSub() {
        const subscribers = new Set();

        const sub = fn => {
            subscribers.add(fn);
            return () => {
                subscribers.delete(fn);
            };
        };

        const pub = (data, name) => subscribers.forEach(fn => fn(data, name));
        return Object.freeze({pub, sub});
    }
}

const EventEmitter = new ULANZIEventEmitter();
