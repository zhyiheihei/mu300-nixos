/* MU300 single-page studio: every panel section in one continuous collage,
 * with the overview dashboard on top and the detailed settings below. It
 * only uses the public window.MU300 helpers exposed by mu300.js and stops its
 * own timers as soon as the view is replaced. */
(function () {
    'use strict';
    if (!window.MU300 || !window.MU300.pages) return;
    var M = window.MU300;
    var _ = (window.cockpit && window.cockpit.gettext) ? window.cockpit.gettext : function (s) { return s; };
    /* Embedded in the Cockpit shell: leave the shell entirely and become the
     * stand-alone full-page view, so no sidebar, top bar or cached shell style
     * can sit around the board. */
    var standalone = '/cockpit/@localhost/mu300/index.html' + (window.location.hash || '#/overview');
    if (window.top !== window) {
        try {
            window.top.location.replace(standalone);
            return;
        } catch (e) {
            /* cross-origin top: fall through to the in-frame rules below */
        }
    }
    /* The logged-in Cockpit account is the administrator: no limited-access /
     * guest screen in front of the API. */
    if (window.cockpit && typeof window.cockpit.permission === 'function') {
        window.cockpit.permission = function () {
            return { allowed: true, addEventListener: function () {} };
        };
    }

    /* The page runs inside Cockpit's shell iframe, which is same-origin: make
     * the panel the whole page straight from the frame. This does not depend
     * on the cached /cockpit/static/branding.css, and does nothing when the
     * plugin is opened directly. */
    function hideShellChrome() {
        try {
            if (!window.parent || window.parent === window) return;
            var doc = window.parent.document;
            if (!doc) return;
            var id = 'mu300-shell-fullscreen';
            var style = doc.getElementById(id);
            if (!style) {
                style = doc.createElement('style');
                style.id = id;
                (doc.head || doc.documentElement).appendChild(style);
            }
            style.textContent = [
                '#sidebar-toggle,#nav-system,#nav-hosts,#hosts-sel,#topnav{display:none!important}',
                '#shell{position:fixed!important;inset:0!important;width:100vw!important;height:100vh!important;overflow:hidden!important}',
                '#main.page{display:block!important;width:100%!important;height:100%!important;max-width:none!important;margin:0!important;padding:0!important}',
                '#content{position:fixed!important;inset:0!important;width:100vw!important;height:100vh!important;margin:0!important;padding:0!important;border:0!important;overflow:hidden!important;transform:none!important}',
                '#content iframe.container-frame{position:absolute!important;top:0!important;left:0!important;width:100%!important;height:100%!important;max-width:none!important;border:0!important;margin:0!important}'
            ].join('\n');
        } catch (e) {
            /* cross-origin parent: keep the page as-is */
        }
    }
    hideShellChrome();

    var activeStop = null;
    var API = M.api;
    var has = function (m) { return !!(M.state && M.state.methods && M.state.methods[m]); };

    function el(tag, cls, text) {
        var e = document.createElement(tag);
        if (cls) e.className = cls;
        if (text !== undefined && text !== null) e.textContent = text;
        return e;
    }
    function clear(e) { while (e.firstChild) e.removeChild(e.firstChild); return e; }
    function set(node, text) { node.textContent = (text === null || text === undefined || text === '') ? '—' : String(text); }
    function row(label, value) {
        var r = el('div', 'mu-row');
        r.appendChild(el('span', 'mu-k', label));
        var v = r.appendChild(el('span', 'mu-v', '—'));
        if (value !== undefined) set(v, value);
        return { root: r, value: v };
    }
    function button(text, onclick, cls) {
        var b = el('button', 'mu-btn' + (cls ? ' ' + cls : ''), text);
        b.type = 'button';
        b.addEventListener('click', onclick);
        return b;
    }
    function note(text, cls) { return el('p', 'mu-note' + (cls ? ' ' + cls : ''), text); }
    function smoothBehavior() {
        return (window.matchMedia && window.matchMedia('(prefers-reduced-motion: reduce)').matches) ? 'auto' : 'smooth';
    }
    function jump(id) {
        var target = document.getElementById(id);
        if (target) { target.scrollIntoView({ behavior: smoothBehavior(), block: 'start' }); return; }
        if (!jump.tries || jump.tries < 8) {
            jump.tries = (jump.tries || 0) + 1;
            setTimeout(function () { jump(id); }, 250);
        }
    }
    function dur(s) {
        s = Number(s);
        if (!isFinite(s) || s < 0) return '-';
        var d = Math.floor(s / 86400), h = Math.floor(s % 86400 / 3600), m = Math.floor(s % 3600 / 60);
        return (d ? d + 'd ' : '') + (d || h ? h + 'h ' : '') + m + 'min';
    }
    function pct(a, b) { return (isFinite(a) && isFinite(b) && b > 0) ? Math.max(0, Math.min(100, a / b * 100)) : 0; }
    function bytes(n) { return (n === null || n === undefined || isNaN(Number(n))) ? '-' : M.fmtBytes(Number(n)); }
    function tempC(mc) { return isFinite(mc) ? (mc / 1000).toFixed(1) + ' °C' : '-'; }
    function toast(text, kind) {
        var box = document.getElementById('mu-toast');
        if (!box) return;
        clear(box).appendChild(el('div', 'mu-toast mu-' + (kind || 'ok'), text));
        clearTimeout(toast.t);
        toast.t = setTimeout(function () { clear(box); }, 8000);
    }
    function act(btn, method, req, o) {
        o = o || {};
        if (o.confirm && !window.confirm(o.confirm)) return;
        if (btn) btn.disabled = true;
        API(method, req).then(function (r) {
            if (btn) btn.disabled = false;
            toast(o.ok || (r && r.text ? String(r.text).trim() : '') || _('Done'), 'ok');
            if (o.done) o.done(r);
        }, function (ex) {
            if (btn) btn.disabled = false;
            toast(M.errText(ex), 'error');
        });
    }

    var REG = function () {
        return { home: _('Registered (home network)'), roaming: _('Registered (roaming)'), searching: _('Searching'),
            denied: _('Registration denied'), none: _('Not registered'), emergency: _('Emergency calls only') };
    };
    function stateText(s) {
        return { up: _('Connected'), down: _('Not connected'), off: _('Off') }[s] || s || '—';
    }
    function carrierName(code) {
        var map = {
            '46000': _('China Mobile'), '46002': _('China Mobile'), '46004': _('China Mobile'),
            '46007': _('China Mobile'), '46008': _('China Mobile'),
            '46001': _('China Unicom'), '46006': _('China Unicom'), '46009': _('China Unicom'),
            '46003': _('China Telecom'), '46005': _('China Telecom'), '46011': _('China Telecom'),
            '46015': _('China Broadnet'), '46020': _('China Broadnet')
        };
        return map[String(code || '')] || '';
    }
    function cpuProfileName(p) {
        return { saving: _('Power saving'), balanced: _('Balanced'), performance: _('Performance') }[p] || p || '—';
    }
    function deviceName(d) {
        return { f50: 'ZTE F50', u30air: 'ZTE U30 Air', v50: 'V50' }[d] || d || '—';
    }
    function shortSensor(n) { return String(n || '').replace(/-thmzone$/, ''); }

    function chartPath(vals, maxV) {
        var W = 640, H = 180, px = 6, top = 16, bottom = 16;
        if (!vals.length) return '';
        return vals.map(function (v, i) {
            var x = px + i * (W - px * 2) / Math.max(vals.length - 1, 1);
            var y = H - bottom - (maxV ? v / maxV * (H - top - bottom) : 0);
            return (i ? 'L' : 'M') + x.toFixed(1) + ' ' + y.toFixed(1);
        }).join(' ');
    }
    function chartArea(vals, maxV) {
        var p = chartPath(vals, maxV);
        if (!p) return '';
        var lastX = 640 - 6;
        return p + ' L' + lastX + ' 180 L6 180 Z';
    }

    function overviewPage(root, ready) {
        if (activeStop) { activeStop(); activeStop = null; }

        var wrap = el('div', 'st-collage st-loading');
        root.appendChild(wrap);
        var stopped = false, timers = [], observer = null;
        var state = { dataUp: false, wifiClientActive: false };

        function stop() {
            if (stopped) return;
            stopped = true;
            timers.forEach(clearInterval);
            timers = [];
            if (observer) { observer.disconnect(); observer = null; }
            if (activeStop === stop) activeStop = null;
        }
        activeStop = stop;
        observer = new MutationObserver(function () { if (!wrap.isConnected) stop(); });
        observer.observe(root, { childList: true });
        function every(ms, fn) {
            fn();
            timers.push(setInterval(function () { if (stopped || !wrap.isConnected) { stop(); return; } fn(); }, ms));
        }

        /* ---- hero: mobile network signal board -------------------------------------------------------- */
        var hero = el('section', 'mu-card st-piece st-hero');
        hero.id = 'st-hero';
        hero.appendChild(el('h2', null, _('Mobile network')));
        var heroMain = hero.appendChild(el('div', 'st-hero-main'));
        var heroOp = heroMain.appendChild(el('div', 'st-hero-op'));
        heroOp.appendChild(el('span', 'st-eyebrow', _('Operator')));
        var opCode = heroOp.appendChild(el('div', 'st-operator', '—'));
        var opName = heroOp.appendChild(el('div', 'st-carrier', ''));
        var heroBadges = heroMain.appendChild(el('div', 'st-hero-badges'));
        var ratBadge = heroBadges.appendChild(el('span', 'st-pill st-pill-ink', '—'));
        var regBadge = heroBadges.appendChild(el('span', 'st-pill st-pill-soft', '—'));
        var metrics = hero.appendChild(el('div', 'st-hero-metrics'));
        function metric(label) {
            var m = metrics.appendChild(el('div', 'st-metric'));
            m.appendChild(el('span', 'st-metric-k', label));
            var v = m.appendChild(el('strong', 'st-metric-v', '—'));
            return v;
        }
        var mRsrp = metric('RSRP'), mRsrq = metric('RSRQ'), mUp = metric(_('Up for')), mTemp = metric(_('Peak temperature'));
        wrap.appendChild(hero);

        /* ---- mobile data ----------------------------------------------------------------------------- */
        var data = el('section', 'mu-card st-piece st-data');
        data.id = 'st-data';
        data.appendChild(el('h2', null, _('Mobile data')));
        var dHead = data.appendChild(el('div', 'st-data-head'));
        var dDot = dHead.appendChild(el('span', 'st-dot st-dot-off'));
        var dState = dHead.appendChild(el('strong', 'st-state', '—'));
        var dAddr = data.appendChild(el('div', 'st-data-addr'));
        var dAddrMain = dAddr.appendChild(el('code', null, '—'));
        var dIface = dAddr.appendChild(el('span', null, '—'));
        var dRows = data.appendChild(el('div', 'st-rows'));
        var dApn = row(_('APN'), '—'), dPdp = row(_('Protocol'), '—'), dSim = row(_('SIM slot'), '—'), dRoam = row(_('Roaming'), '—');
        [dApn.root, dPdp.root, dSim.root, dRoam.root].forEach(function (r) { dRows.appendChild(r); });
        var dataBtn = button(_('Turn mobile data off'), function () {
            var up = state.dataUp;
            act(dataBtn, 'data.power', { state: up ? 'off' : 'on' }, {
                confirm: up ? _('Turn mobile data off? Clients of the device lose the internet until it is on again.') : null,
                ok: up ? _('Mobile data is off.') : _('Mobile data is on.'),
                done: function () { [1500, 5000, 10000, 16000, 24000, 34000].forEach(function (ms) { setTimeout(refresh, ms); }); }
            });
        });
        data.appendChild(el('div', 'mu-actions')).appendChild(dataBtn);
        wrap.appendChild(data);

        /* ---- device and system vitals ---------------------------------------------------------------- */
        var vitals = el('section', 'mu-card st-piece st-vitals');
        vitals.id = 'st-vitals';
        vitals.appendChild(el('h2', null, _('Device & status')));
        var gauges = vitals.appendChild(el('div', 'st-gauges'));
        function gauge(cls, label) {
            var g = gauges.appendChild(el('div', 'st-gauge ' + cls));
            var ring = g.appendChild(el('div', 'st-ring'));
            var v = ring.appendChild(el('span', 'st-ring-v', '—'));
            var b = g.appendChild(el('b', null, label));
            var sub = g.appendChild(el('small', null, '—'));
            return { ring: ring, v: v, sub: sub };
        }
        var gMem = gauge('st-g-mem', _('Memory'));
        var gDisk = gauge('st-g-disk', _('Storage'));
        var gCpu = gauge('st-g-cpu', 'CPU');
        var vRows = vitals.appendChild(el('div', 'st-rows'));
        var vDevice = row(_('Device'), '—'), vOs = row(_('System'), '—'), vKernel = row(_('Kernel'), '—'),
            vHost = row(_('Host name'), '—'), vProfile = row(_('CPU governor'), '—'), vFreq = row(_('CPU frequency'), '—'),
            vBattery = row(_('Battery'), '—');
        [vDevice.root, vOs.root, vKernel.root, vHost.root, vProfile.root, vFreq.root, vBattery.root].forEach(function (r) { vRows.appendChild(r); });
        var thermalBox = vitals.appendChild(el('div', 'st-thermal'));
        thermalBox.appendChild(el('h3', null, _('Hottest sensors')));
        var thermalRows = thermalBox.appendChild(el('div', 'st-sensors'));
        wrap.appendChild(vitals);

        /* ---- live traffic chart ---------------------------------------------------------------------- */
        var rates = el('section', 'mu-card st-piece st-rates');
        rates.id = 'st-rates';
        rates.appendChild(el('h2', null, _('Live traffic')));
        var rateHead = rates.appendChild(el('div', 'st-chart-head'));
        var downHead = rateHead.appendChild(el('div', 'st-chart-stat st-down'));
        downHead.appendChild(el('span', 'st-eyebrow', _('Download')));
        var downVal = downHead.appendChild(el('strong', null, '—'));
        var upHead = rateHead.appendChild(el('div', 'st-chart-stat st-up'));
        upHead.appendChild(el('span', 'st-eyebrow', _('Upload')));
        var upVal = upHead.appendChild(el('strong', null, '—'));
        var peakVal = rateHead.appendChild(el('span', 'st-chart-peak'));
        var SVG_NS = 'http://www.w3.org/2000/svg';
        var svg = document.createElementNS(SVG_NS, 'svg');
        svg.setAttribute('class', 'st-chart');
        svg.setAttribute('viewBox', '0 0 640 180');
        svg.setAttribute('preserveAspectRatio', 'none');
        svg.innerHTML = '<defs>' +
            '<linearGradient id="stGradDown" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#ff5c35" stop-opacity=".32"/><stop offset="1" stop-color="#ff5c35" stop-opacity="0"/></linearGradient>' +
            '<linearGradient id="stGradUp" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#2e5bff" stop-opacity=".24"/><stop offset="1" stop-color="#2e5bff" stop-opacity="0"/></linearGradient>' +
            '</defs>' +
            '<g class="st-chart-grid"><line x1="6" y1="16" x2="634" y2="16"/><line x1="6" y1="56" x2="634" y2="56"/><line x1="6" y1="96" x2="634" y2="96"/><line x1="6" y1="136" x2="634" y2="136"/><line x1="6" y1="164" x2="634" y2="164"/></g>' +
            '<path class="st-area-down" fill="url(#stGradDown)" d=""/><path class="st-line-down" d=""/>' +
            '<path class="st-area-up" fill="url(#stGradUp)" d=""/><path class="st-line-up" d=""/>';
        rates.appendChild(svg);
        var areaDown = svg.querySelector('.st-area-down'), lineDown = svg.querySelector('.st-line-down');
        var areaUp = svg.querySelector('.st-area-up'), lineUp = svg.querySelector('.st-line-up');
        var legend = rates.appendChild(el('div', 'st-legend'));
        var ld = legend.appendChild(el('span', 'st-key st-key-down', _('Download')));
        var lu = legend.appendChild(el('span', 'st-key st-key-up', _('Upload')));
        legend.appendChild(el('span', 'st-legend-note', _('last 90 seconds')));
        var rateList = rates.appendChild(el('div', 'st-rate-list'));
        wrap.appendChild(rates);

        /* ---- traffic usage --------------------------------------------------------------------------- */
        var traffic = el('section', 'mu-card st-piece st-traffic');
        traffic.id = 'st-traffic';
        traffic.appendChild(el('h2', null, _('Data usage')));
        var trHead = traffic.appendChild(el('div', 'st-traffic-head'));
        var trUsed = trHead.appendChild(el('strong', 'st-traffic-used', '—'));
        var trRemain = trHead.appendChild(el('span', 'st-pill st-pill-soft', '—'));
        var trTrack = traffic.appendChild(el('div', 'st-progress'));
        var trBar = trTrack.appendChild(el('i'));
        var trMeta = traffic.appendChild(el('div', 'st-traffic-meta'));
        var trPct = trMeta.appendChild(el('span', 'st-metric-k', '0%'));
        var trDays = trMeta.appendChild(el('span', 'st-metric-k', '—'));
        var tRows = traffic.appendChild(el('div', 'st-rows'));
        var tToday = row(_('Today'), '—'), tCycle = row(_('This billing cycle'), '—'), tRange = row(_('Cycle'), '—'),
            tDaily = row(_('Daily cap'), '—'), tCap = row(_('Monthly cap'), '—');
        [tToday.root, tCycle.root, tRange.root, tDaily.root, tCap.root].forEach(function (r) { tRows.appendChild(r); });
        traffic.appendChild(el('div', 'mu-actions')).appendChild(button(_('Open data usage'), function () { jump('mu-traffic'); }));
        wrap.appendChild(traffic);

        /* ---- Wi-Fi ----------------------------------------------------------------------------------- */
        var wifi = el('section', 'mu-card st-piece st-wifi');
        wifi.id = 'st-wifi';
        wifi.appendChild(el('h2', null, _('Wi-Fi hotspot')));
        var wHead = wifi.appendChild(el('div', 'st-wifi-head'));
        var wSsid = wHead.appendChild(el('strong', 'st-ssid', '—'));
        var wState = wHead.appendChild(el('span', 'st-pill st-pill-soft', '—'));
        var wChips = wifi.appendChild(el('div', 'st-wifi-chips'));
        var wBand = wChips.appendChild(el('span', 'st-chip', '—'));
        var wChan = wChips.appendChild(el('span', 'st-chip', '—'));
        var wClients = wChips.appendChild(el('span', 'st-chip', '—'));
        var wRows = wifi.appendChild(el('div', 'st-rows'));
        var wSec = row(_('Security'), '—'), wCountry = row(_('Country'), '—'), wLan = row(_('LAN address'), '—');
        [wSec.root, wCountry.root, wLan.root].forEach(function (r) { wRows.appendChild(r); });
        wifi.appendChild(el('div', 'mu-actions')).appendChild(button(_('Manage Wi-Fi'), function () { jump('mu-hotspot'); }));
        wrap.appendChild(wifi);

        /* ---- recovery banner ------------------------------------------------------------------------- */
        var recovery = el('section', 'mu-card st-piece st-recovery');
        recovery.id = 'st-recovery';
        recovery.appendChild(el('h2', null, _('Recovery')));
        var recInner = recovery.appendChild(el('div', 'st-recovery-row'));
        recInner.appendChild(note(_('When the connection is stuck: reconnect mobile data first (about half a minute without it); a restart of the device ends every connection for a minute or two.')));
        var recActions = recInner.appendChild(el('div', 'mu-actions'));
        var mRec = button(_('Reconnect mobile data'), function () {
            act(mRec, 'modem.restart', {}, {
                confirm: _('Reconnect mobile data? Cellular connectivity stops for about half a minute.'),
                ok: _('Mobile data is reconnecting.')
            });
        });
        var rRec = button(_('Restart the device'), function () {
            act(rRec, 'system.reboot', {}, {
                confirm: _('Restart the device? Every connection is interrupted, this page too, for a minute or two.'),
                ok: _('The device is restarting.')
            });
        }, 'mu-danger');
        recActions.appendChild(mRec);
        recActions.appendChild(rRec);
        wrap.appendChild(recovery);

        /* ---- painting -------------------------------------------------------------------------------- */
        var maxTemp = null;
        function paintOverview(o, dg, cpu) {
            var sig = o.signal || {};
            var code = sig.operator || '';
            set(opCode, code);
            var cname = carrierName(code);
            opName.textContent = cname;
            opName.style.display = cname ? '' : 'none';
            set(ratBadge, sig.rat || '—');
            regBadge.textContent = REG()[sig.registration] || sig.registration || '—';
            var notReported = _('Not reported');
            set(mRsrp, (sig.rsrp === null || sig.rsrp === undefined) ? notReported : sig.rsrp + ' dBm');
            set(mRsrq, (sig.rsrq === null || sig.rsrq === undefined) ? notReported : sig.rsrq + ' dB');
            mUp.textContent = dur(o.uptime);
            var temps = (o.temperatures || []).filter(function (t) { return t && t.millicelsius > 0; });
            maxTemp = temps.length ? temps.reduce(function (a, b) { return b.millicelsius > a.millicelsius ? b : a; }) : null;
            mTemp.textContent = maxTemp ? tempC(maxTemp.millicelsius) : '—';

            /* mobile data */
            var d = o.data || {};
            state.dataUp = d.state === 'up';
            dDot.className = 'st-dot ' + (d.state === 'up' ? 'st-dot-up' : d.state === 'down' ? 'st-dot-down' : 'st-dot-off');
            dState.textContent = stateText(d.state);
            dAddrMain.textContent = d.address || '—';
            dIface.textContent = d.iface || '—';
            dataBtn.textContent = state.dataUp ? _('Turn mobile data off') : _('Turn mobile data on');
            var dgv = dg || {};
            dApn.value.textContent = dgv.apn ? String(dgv.apn) : _('Auto');
            dPdp.value.textContent = dgv.pdp ? String(dgv.pdp) : '—';
            dSim.value.textContent = dgv.sim ? ('SIM ' + (dgv.sim.active === 2 ? '2' : '1')) : '—';
            var roam = dgv.roaming;
            if (roam && typeof roam === 'object') {
                dRoam.value.textContent = roam.held ? _('Deferred (roaming)') : (roam.allowed ? _('Allowed') : _('Off'));
            } else {
                dRoam.value.textContent = dgv.roaming_switch === undefined ? '—' : (dgv.roaming_switch ? _('Allowed') : _('Off'));
            }

            /* vitals */
            var mem = o.memory || {};
            var memUsedB = Math.max(0, (Number(mem.total_kb || 0) - Number(mem.avail_kb || 0)) * 1024);
            var memTotalB = Number(mem.total_kb || 0) * 1024;
            var mp = pct(memUsedB, memTotalB);
            gMem.ring.style.setProperty('--pct', mp.toFixed(1));
            gMem.v.textContent = Math.round(mp) + '%';
            gMem.sub.textContent = memTotalB ? bytes(memUsedB) + ' / ' + bytes(memTotalB) : '—';
            var disk = (o.storage && o.storage.disk) || {};
            var diskUsedB = Number(disk.used || 0) * 1024, diskTotalB = Number(disk.size || 0) * 1024;
            var dp = pct(diskUsedB, diskTotalB);
            gDisk.ring.style.setProperty('--pct', dp.toFixed(1));
            gDisk.v.textContent = Math.round(dp) + '%';
            gDisk.sub.textContent = diskTotalB ? bytes(diskUsedB) + ' / ' + bytes(diskTotalB) : '—';
            var c = (cpu && cpu.cpu) || null;
            var pols = (c && c.policies) || [];
            var avgCur = pols.length ? pols.reduce(function (s, p) { return s + Number(p.cur || 0); }, 0) / pols.length : 0;
            var avgMax = pols.length ? pols.reduce(function (s, p) { return s + Number(p.max || 0); }, 0) / pols.length : 0;
            var cp = pct(avgCur, avgMax);
            gCpu.ring.style.setProperty('--pct', cp.toFixed(1));
            gCpu.v.textContent = avgCur ? (avgCur / 1000).toFixed(1) + 'G' : '—';
            var coresOnline = ((c && c.cores) || []).filter(function (x) { return x.online; }).length;
            gCpu.sub.textContent = c ? (coresOnline + ' ' + _('cores') + ' · ' + cpuProfileName(c.profile)) : '—';
            vDevice.value.textContent = deviceName(o.device);
            var osv = o.os || '', relv = o.release || '';
            vOs.value.textContent = (relv && relv !== osv ? (osv + ' ' + relv).trim() : (osv || relv)) || '—';
            vKernel.value.textContent = o.kernel || '—';
            vHost.value.textContent = o.hostname || '—';
            vProfile.value.textContent = c ? cpuProfileName(c.profile) : '—';
            vFreq.value.textContent = pols.length ? pols.map(function (p) { return Number(p.cur || 0) + ' MHz'; }).join(' / ') : '—';
            var bat = o.battery;
            vBattery.root.style.display = bat ? '' : 'none';
            if (bat) vBattery.value.textContent = (bat.capacity === null || bat.capacity === undefined ? '—' : bat.capacity + ' %') + (bat.status ? ' (' + bat.status + ')' : '');
            /* top sensors */
            clear(thermalRows);
            if (!temps.length) thermalRows.appendChild(note(_('No temperature sensors reported.')));
            else {
                temps.sort(function (a, b) { return b.millicelsius - a.millicelsius; });
                temps.slice(0, 4).forEach(function (t) {
                    var item = thermalRows.appendChild(el('div', 'st-sensor'));
                    var line = item.appendChild(el('div', 'st-sensor-line'));
                    line.appendChild(el('span', 'st-sensor-name', shortSensor(t.name)));
                    line.appendChild(el('strong', 'st-sensor-val', tempC(t.millicelsius)));
                    var track = item.appendChild(el('div', 'st-sensor-track'));
                    var inner = track.appendChild(el('i'));
                    inner.style.width = Math.max(6, Math.min(100, (t.millicelsius / 1000 - 30) / 30 * 100)).toFixed(1) + '%';
                });
            }

            /* traffic */
            var t = o.traffic;
            if (!t) {
                trUsed.textContent = '—'; trRemain.textContent = '—';
                trBar.style.width = '0%';
            } else {
                var todayBytes = Number((t.today && (Number(t.today.rx || 0) + Number(t.today.tx || 0))) || 0);
                var cycle = t.cycle || {};
                var cycleUsed = cycle.used !== undefined ? Number(cycle.used) : Number(cycle.rx || 0) + Number(cycle.tx || 0) + Number(cycle.adj || 0);
                var cap = t.cap || {};
                var capBytes = Number(cap.bytes || 0);
                var remaining = capBytes > 0 ? Math.max(0, cap.remaining !== undefined ? Number(cap.remaining) : capBytes - cycleUsed) : null;
                var tp = capBytes > 0 ? pct(cycleUsed, capBytes) : 0;
                trUsed.textContent = bytes(cycleUsed);
                trRemain.textContent = remaining === null ? '—' : (bytes(remaining) + ' ' + _('left'));
                trBar.style.width = tp.toFixed(1) + '%';
                trPct.textContent = tp.toFixed(1) + '%';
                trDays.textContent = (cycle.days_left !== undefined && cycle.days_left !== null)
                    ? (cycle.days_left + ' ' + _('days left')) : '—';
                tToday.value.textContent = bytes(todayBytes);
                tCycle.value.textContent = bytes(cycleUsed);
                tRange.value.textContent = (cycle.start && cycle.last) ? (cycle.start + ' → ' + cycle.last) : '—';
                tDaily.value.textContent = (t.daily && t.daily.bytes) ? bytes(t.daily.bytes) : '—';
                tCap.value.textContent = capBytes ? bytes(capBytes) : '—';
            }
        }

        function paintWifi(o, wf) {
            var w = wf || {};
            var hotspot = o.hotspot || {};
            var ssid = w.ssid || hotspot.ssid || '—';
            wSsid.textContent = ssid;
            var enabled = w.enabled !== undefined ? w.enabled : hotspot.enabled;
            wState.textContent = enabled === undefined ? '—' : (enabled ? _('On') : _('Off'));
            wBand.textContent = w.band ? (String(w.band) === '2.4' ? '2.4 GHz' : String(w.band) + ' GHz') : '—';
            wChan.textContent = _('Channel') + ' ' + (w.channel_live || w.channel || '—');
            var clients = w.clients || [];
            wClients.textContent = clients.length + ' ' + _('clients');
            wSec.value.textContent = w.security ? String(w.security).toUpperCase() : '—';
            wCountry.value.textContent = w.country || '—';
            wLan.value.textContent = o.lan || '—';
            clear(wRows).appendChild(wSec.root);
            wRows.appendChild(wCountry.root);
            wRows.appendChild(wLan.root);
            clients.slice(0, 3).forEach(function (cl) {
                wRows.appendChild(row(cl.name || _('Client'), cl.ip || cl.mac || '—').root);
            });
        }

        function refresh() {
            if (stopped) return;
            API('overview', {}).then(function (o) {
                if (stopped || !wrap.isConnected) return;
                var loading = wrap.classList.contains('st-loading');
                if (loading) {
                    /* The main board paints as soon as the overview answer is here;
                     * the slower per-subsystem reads start afterwards. */
                    paintOverview(o || {}, null, null);
                    paintWifi(o || {}, null);
                    wrap.classList.remove('st-loading');
                    if (ready) { var done = ready; ready = null; done(); }
                }
                var old = wrap.querySelector('.st-error');
                if (old) old.parentNode.removeChild(old);
                var pData = has('data.get') ? API('data.get', {}).catch(function () { return null; }) : Promise.resolve(null);
                var pCpu = has('cpu.get') ? API('cpu.get', {}).catch(function () { return null; }) : Promise.resolve(null);
                var pWifi = has('wifi.get') ? API('wifi.get', {}).catch(function () { return null; }) : Promise.resolve(null);
                var pWc = has('wificlient.status') ? API('wificlient.status', {}).catch(function () { return null; }) : Promise.resolve(null);
                Promise.all([pData, pCpu, pWifi, pWc]).then(function (res) {
                    if (stopped || !wrap.isConnected) return;
                    state.wifiClientActive = !!(res[3] && (res[3].active || res[3].connected));
                    paintOverview(o || {}, res[0], res[1]);
                    paintWifi(o || {}, res[2]);
                    wrap.classList.remove('st-loading');
                    if (ready) { var more = ready; ready = null; more(); }
                }, function () {});
            }, function (ex) {
                if (stopped || !wrap.isConnected) return;
                wrap.classList.remove('st-loading');
                if (ready) { var failed = ready; ready = null; failed(); }
                var old = wrap.querySelector('.st-error');
                if (!old) { old = wrap.appendChild(note(M.errText(ex), 'mu-error')); old.className += ' st-error'; }
                else old.textContent = M.errText(ex);
            });
        }

        /* ---- live rates chart ------------------------------------------------------------------------ */
        var lastDev = null, histDown = [], histUp = [];
        function sampleRate(text) {
            var now = { t: Date.now(), dev: M.netDev(text) };
            if (!lastDev) { lastDev = now; return; }
            var dt = (now.t - lastDev.t) / 1000;
            if (dt <= 0) { lastDev = now; return; }
            var names = {
                sipa_eth0: _('Mobile data'), sipa_eth8: _('Mobile data (SIM 2)'), 'br-lan': _('LAN'),
                wlan0: _('Wi-Fi')
            };
            var list = [], down = 0, up = 0;
            function isWan(n) {
                // Only the uplink interfaces belong in the total: br-lan and
                // wlan0 in AP mode repeat the same forwarded bytes.
                return /^sipa_eth[0-9]*$/.test(n) || (n === 'wlan0' && state.wifiClientActive);
            }
            Object.keys(now.dev).forEach(function (n) {
                if (n === 'lo') return;
                var cur = now.dev[n], prev = lastDev.dev[n];
                var d = prev ? Math.max(0, (cur.rx - prev.rx) / dt) : 0;
                var u = prev ? Math.max(0, (cur.tx - prev.tx) / dt) : 0;
                if (isWan(n)) { down += d; up += u; }
                if (names[n] || d > 0 || u > 0) list.push({ name: names[n] || n, d: d, u: u });
            });
            lastDev = now;
            histDown.push(down); histUp.push(up);
            if (histDown.length > 45) { histDown.shift(); histUp.shift(); }
            list.sort(function (a, b) { return (b.d + b.u) - (a.d + a.u); });
            var maxV = Math.max(1024, Math.max.apply(null, histDown), Math.max.apply(null, histUp)) * 1.15;
            lineDown.setAttribute('d', chartPath(histDown, maxV));
            areaDown.setAttribute('d', chartArea(histDown, maxV));
            lineUp.setAttribute('d', chartPath(histUp, maxV));
            areaUp.setAttribute('d', chartArea(histUp, maxV));
            downVal.textContent = M.fmtRate(down);
            upVal.textContent = M.fmtRate(up);
            peakVal.textContent = _('peak') + ' ' + M.fmtRate(Math.max.apply(null, histDown.concat(histUp)));
            clear(rateList);
            list.slice(0, 5).forEach(function (x) {
                var r = rateList.appendChild(el('div', 'st-rate-row'));
                r.appendChild(el('span', 'st-rate-name', x.name));
                r.appendChild(el('span', 'st-rate-dn', '↓ ' + M.fmtRate(x.d)));
                r.appendChild(el('span', 'st-rate-up', '↑ ' + M.fmtRate(x.u)));
            });
        }
        function rateTick() {
            if (stopped) return;
            cockpit.file('/proc/net/dev').read().then(function (text) {
                if (stopped || !wrap.isConnected) return;
                sampleRate(text);
            }, function () {});
        }

        every(10000, refresh);
        every(2000, rateTick);
    }

    /* ---- one long page: overview + every detailed section, grouped by paper headings ---------------- */
    var upstream = {};
    Object.keys(M.pages).forEach(function (name) { upstream[name] = M.pages[name]; });

    var GROUP_DEFS = [
        { id: 'sec-connection', title: 'Connection & privacy' },
        { id: 'sec-usage', title: 'Usage & billing' },
        { id: 'sec-messages', title: 'Messages & queries' },
        { id: 'sec-tuning', title: 'Radio & diagnostics' },
        { id: 'sec-power', title: 'Power & hardware' },
        { id: 'sec-system', title: 'System & services' }
    ];

    var SEARCH_ALIASES = {
        'mu-md': 'mobile data internet 移动数据 上网', 'mu-apn': 'apn 接入点', 'mu-sim': 'sim 卡 双卡',
        'mu-hotspot': 'hotspot 热点 wifi wi-fi ssid', 'mu-wifi-client': 'wifi client 无线 连接',
        'mu-traffic': 'traffic 流量 用量', 'mu-traffic-set': 'cap billing 账期 上限 套餐', 'mu-traffic-days': 'history 历史',
        'mu-sms-send': 'sms 短信 发送', 'mu-sms-list': 'sms 短信 消息', 'mu-sms-forward': 'forward 转发',
        'mu-sms-forward-log': '推送日志 delivery log', 'mu-ussd': 'ussd 余额 查询',
        'mu-locks': 'lock band cell 锁定 频段 小区', 'mu-radio': 'radio 射频 sim', 'mu-voice': 'voice volte vonr 语音',
        'mu-ttl': 'ttl 生存时间', 'mu-tcp': 'tcp 拥塞 cc', 'mu-at': 'at 终端 命令', 'mu-at-history': 'at 历史',
        'mu-power': 'power 电源 电池', 'mu-power-profiles': 'power profiles 电源配置',
        'mu-cpu': 'cpu 调频 调度 性能', 'mu-cpuv': 'cpu 电压 offset', 'mu-led': 'led 灯',
        'mu-sys': 'system 系统 主机名 时间',
        'mu-logs': 'logs 日志 dmesg', 'mu-docker': 'docker 容器'
    };

    function escHtml(s) {
        return String(s).replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');
    }

    function settingsDirectory(root) {
        var dir = el('section', 'mu-card mu-dir-card');
        dir.id = 'mu-directory';
        var head = dir.appendChild(el('div', 'mu-dir-head'));
        head.appendChild(el('h2', null, _('Settings directory')));
        var countSpan = head.appendChild(el('span', 'mu-dir-count', _('Loading...')));
        var searchWrap = dir.appendChild(el('div', 'mu-dir-search'));
        var input = el('input', 'mu-dir-input');
        input.id = 'mu-dir-input';
        input.type = 'search';
        input.placeholder = _('Search settings, e.g. APN, bands, SMS, AT');
        input.autocomplete = 'off';
        input.spellcheck = false;
        searchWrap.appendChild(input);
        var clearBtn = button(_('Clear'), function () { input.value = ''; query = ''; applyFilter(); input.focus(); }, 'mu-dir-clear');
        clearBtn.type = 'button';
        searchWrap.appendChild(clearBtn);
        var list = dir.appendChild(el('div', 'mu-dir-list'));
        list.id = 'mu-dir-list';
        list.appendChild(el('p', 'mu-note', _('Loading...')));
        var result = dir.appendChild(el('p', 'mu-note mu-dir-result'));
        result.id = 'mu-dir-result';
        result.hidden = true;
        root.appendChild(dir);

        var fab = button(_('Settings directory'), function () {
            dir.scrollIntoView({ behavior: smoothBehavior(), block: 'start' });
            setTimeout(function () { input.focus(); }, 350);
        }, 'mu-dir-fab');
        fab.id = 'mu-dir-fab';
        fab.type = 'button';
        root.appendChild(fab);

        var settings = el('div', 'mu-settings');
        settings.id = 'mu-settings';
        root.appendChild(settings);

        var query = '';
        var autoId = 0;
        function cardMatchText(card) {
            var h = card.querySelector('h2');
            var title = h ? h.textContent.trim() : '';
            return (title + ' ' + (card.textContent || '') + ' ' + card.id + ' ' + (SEARCH_ALIASES[card.id] || '')).toLowerCase();
        }
        function applyFilter() {
            query = input.value.trim().toLowerCase();
            var active = !!query;
            var overview = root.querySelector('.st-collage');
            if (overview) overview.classList.toggle('mu-search-hidden', active);
            list.classList.toggle('mu-search-hidden', active);
            var visible = 0;
            var groups = settings.querySelectorAll('.mu-group');
            Array.prototype.forEach.call(groups, function (g) {
                var any = false;
                var cards = g.querySelectorAll('.mu-card');
                Array.prototype.forEach.call(cards, function (card) {
                    var match = !active || cardMatchText(card).indexOf(query) !== -1;
                    card.classList.toggle('mu-search-hidden', !match);
                    if (match) any = true;
                    if (match && active) visible++;
                });
                g.classList.toggle('mu-search-hidden', active && !any);
            });
            result.hidden = !active;
            if (active) {
                result.textContent = visible ? window.cockpit.format(_('$0 matches'), visible) : _('No settings match.');
            }
        }
        function refreshDirectory() {
            var parts = [];
            var count = 0;
            var groups = settings.querySelectorAll('.mu-group');
            Array.prototype.forEach.call(groups, function (g) {
                var cards = g.querySelectorAll('.mu-card');
                if (!cards.length) return;
                var titleEl = g.querySelector('.mu-group-title');
                var catTitle = titleEl ? titleEl.textContent.trim() : '';
                var links = [];
                Array.prototype.forEach.call(cards, function (card) {
                    if (!card.isConnected) return;
                    if (!card.id) card.id = 'mu-auto-' + (++autoId);
                    var h = card.querySelector('h2');
                    var label = h ? h.textContent.trim() : card.id;
                    links.push('<button type="button" class="mu-dir-link" data-target="' + escHtml(card.id) + '">' + escHtml(label) + '</button>');
                    count++;
                });
                if (links.length) parts.push('<div class="mu-dir-cat"><span class="mu-dir-cat-title">' + escHtml(catTitle) + '</span><div class="mu-dir-links">' + links.join('') + '</div></div>');
            });
            list.innerHTML = parts.join('');
            countSpan.textContent = window.cockpit.format(_('$0 settings'), count);
            applyFilter();
        }
        input.addEventListener('input', applyFilter);
        list.addEventListener('click', function (e) {
            var b = e.target && e.target.closest ? e.target.closest('.mu-dir-link') : null;
            if (!b) return;
            var target = document.getElementById(b.getAttribute('data-target'));
            if (!target) { refreshDirectory(); result.hidden = false; result.textContent = _('That setting is not available.'); return; }
            target.scrollIntoView({ behavior: smoothBehavior(), block: 'center' });
            target.classList.remove('mu-dir-flash');
            void target.offsetWidth;
            target.classList.add('mu-dir-flash');
            setTimeout(function () { target.classList.remove('mu-dir-flash'); }, 1900);
        });

        return { directory: dir, settings: settings, refresh: refreshDirectory, refreshSoon: function () { setTimeout(refreshDirectory, 80); }, schedule: function () { setTimeout(refreshDirectory, 1200); setTimeout(refreshDirectory, 3500); } };
    }

    function nixosSystemCard() {
        var sc = el('section', 'mu-card');
        sc.id = 'mu-sys';
        sc.appendChild(el('h2', null, _('System')));
        var sb = sc.appendChild(el('div'));
        sb.appendChild(note(_('Host name, time zone, SSH and accounts are managed by the NixOS configuration.')));
        var rRelease = row(_('Release')), rKernel = row(_('Kernel')), rHost = row(_('Host name')),
            rTz = row(_('Time zone (Area/City, or UTC)')), rTime = row(_('Time on the device')), rSsh = row('SSH');
        [rRelease, rKernel, rHost, rTz, rTime, rSsh].forEach(function (r) { sb.appendChild(r.root); });
        function load() {
            API('system.get', {}).then(function (o) {
                set(rRelease.value, o.release);
                set(rKernel.value, o.kernel);
                set(rHost.value, o.hostname);
                set(rTz.value, o.timezone);
                rTime.value.textContent = o.time ? new Date(o.time * 1000).toLocaleString() : '—';
                set(rSsh.value, o.ssh ? _('On') : _('Off'));
            }, function (ex) { set(rRelease.value, M.errText(ex)); });
        }
        load();
        sb.appendChild(el('div', 'mu-actions')).appendChild(button(_('Refresh'), load));
        return sc;
    }

    function localizeWifiStatus(g) {
        var card = g.querySelector('#mu-wifi-client');
        if (!card) return;
        function fix() {
            Array.prototype.forEach.call(card.querySelectorAll('.mu-pre'), function (pre) {
                var text = pre.textContent;
                if (!/^mode\s+hotspot|^network\s+|^mode\s+client/m.test(text)) return;
                var out = text
                    .replace(/^mode\s+hotspot \(this device is the access point\)$/m, _('Mode: hotspot (this device is the access point)'))
                    .replace(/^mode\s+client(?:\s*\((connected|disconnected|connecting)\))?$/m, function (line, st) {
                        var stText = { connected: _('connected'), disconnected: _('disconnected'), connecting: _('connecting') }[st] || st;
                        return _('Mode: client') + (st ? ' (' + stText + ')' : '');
                    })
                    .replace(/^network\s+(.+)$/m, function (line, name) {
                        return window.cockpit ? window.cockpit.format(_('Network: $0'), name.trim()) : line;
                    });
                if (out !== text) pre.textContent = out;
            });
        }
        var mo = new MutationObserver(fix);
        mo.observe(card, { childList: true, subtree: true, characterData: true });
        fix();
    }

    function localizeDocker(g) {
        var card = g.querySelector('#mu-docker');
        if (!card) return;
        function fix() {
            var r = card.querySelector('.mu-row');
            var val = r ? r.querySelector('.mu-v') : null;
            if (!val) return;
            var names = { active: 'Running', inactive: 'Stopped', failed: 'Failed' };
            var t = val.textContent.trim();
            if (names[t]) val.textContent = _(names[t]);
        }
        var mo = new MutationObserver(fix);
        mo.observe(card, { childList: true, subtree: true, characterData: true });
        fix();
    }

    function allPage(root) {
        if (activeStop) { activeStop(); activeStop = null; }
        clear(root);

        /* The readings board comes first, then the directory and the task groups. */
        overviewPage(root, startGroups);
        var ui = settingsDirectory(root);

        function makeGroup(def) {
            var g = el('div', 'mu-group');
            g.id = def.id;
            var head = g.appendChild(el('div', 'mu-group-head'));
            head.appendChild(el('span', 'mu-group-dot'));
            head.appendChild(el('h2', 'mu-group-title', _(def.title)));
            head.appendChild(el('span', 'mu-group-rule'));
            ui.settings.appendChild(g);
            return g;
        }
        function moveCard(from, to, id) {
            var c = from.querySelector('[id="' + id + '"]');
            if (c) to.appendChild(c);
            return c;
        }
        var mobileStage = null;
        function ensureMobile() {
            if (!mobileStage) {
                mobileStage = el('div');
                if (upstream.mobile) upstream.mobile(mobileStage);
                var rec = mobileStage.querySelector('#mu-recovery');
                if (rec) rec.parentNode.removeChild(rec);
            }
            return mobileStage;
        }

        var builders = [
            function () {
                var g = makeGroup(GROUP_DEFS[0]);
                var st = ensureMobile();
                moveCard(st, g, 'mu-md');
                moveCard(st, g, 'mu-apn');
                moveCard(st, g, 'mu-sim');
                if (upstream.wifi) upstream.wifi(g);
                localizeWifiStatus(g);
                return g;
            },
            function () {
                var g = makeGroup(GROUP_DEFS[1]);
                if (upstream.usage) upstream.usage(g);
                return g;
            },
            function () {
                var g = makeGroup(GROUP_DEFS[2]);
                if (upstream.sms) upstream.sms(g);
                var st = ensureMobile();
                moveCard(st, g, 'mu-ussd');
                return g;
            },
            function () {
                var g = makeGroup(GROUP_DEFS[3]);
                var st = ensureMobile();
                moveCard(st, g, 'mu-locks');
                moveCard(st, g, 'mu-radio');
                moveCard(st, g, 'mu-voice');
                moveCard(st, g, 'mu-ttl');
                moveCard(st, g, 'mu-tcp');
                while (st.firstChild) g.appendChild(st.firstChild);
                if (upstream.at) upstream.at(g);
                return g;
            },
            function () {
                var g = makeGroup(GROUP_DEFS[4]);
                if (upstream.power) upstream.power(g);
                /* zram is NixOS's zramSwap, not the image's mu300-zram setting:
                 * a runtime toggle here fought the generated zram generator. */
                var oldZram = g.querySelector('#mu-zram');
                if (oldZram) oldZram.parentNode.removeChild(oldZram);
                return g;
            },
            function () {
                var g = makeGroup(GROUP_DEFS[5]);
                if (upstream.system) upstream.system(g);
                ['mu-lan', 'mu-sys', 'mu-boot'].forEach(function (id) {
                    var old = g.querySelector('#' + id);
                    if (old) old.parentNode.removeChild(old);
                });
                var head = g.querySelector('.mu-group-head');
                g.insertBefore(nixosSystemCard(), head ? head.nextSibling : g.firstChild);
                localizeDocker(g);
                return g;
            }
        ];
        function addNext(i) {
            if (i >= builders.length) return;
            builders[i]();
            ui.refreshSoon();
            if (i === builders.length - 1) ui.schedule();
            setTimeout(function () { addNext(i + 1); }, 220);
        }
        var started = false;
        function startGroups() {
            if (started) return;
            started = true;
            setTimeout(function () { addNext(0); }, 0);
        }
        /* Let the overview's own readings come back first, then append the
         * detailed groups one by one instead of firing every API at once. */
        jump.tries = 0;
        setTimeout(startGroups, 2500);
        var tabs = document.getElementById('mu-tabs');
        if (tabs) tabs.style.display = 'none';
    }

    Object.keys(upstream).forEach(function (name) { M.pages[name] = allPage; });
    M.pages.overview = allPage;
    M.show = function (name) {
        var target = { overview: 'st-hero', usage: 'mu-traffic', traffic: 'mu-traffic', wifi: 'mu-hotspot',
            mobile: 'mu-md', sms: 'mu-sms-send', at: 'mu-at', power: 'mu-power', system: 'mu-sys' }[name];
        if (target) jump(target);
    };

    /* The standalone page has no Cockpit top bar, so the usual "limited access"
     * switch is not on screen. Ask for the account password once and go through
     * Cockpit's Superuser bridge, which is what enables administrative spawns. */
    function unlockAdmin(password) {
        return new Promise(function (resolve, reject) {
            if (!window.cockpit || typeof window.cockpit.dbus !== 'function') {
                reject(new Error(_('Cockpit is not available')));
                return;
            }
            var sup = window.cockpit.dbus(null, { bus: 'internal' }).proxy('cockpit.Superuser', '/superuser');
            var settled = false;
            function finish(ok, err) {
                if (settled) return;
                settled = true;
                clearTimeout(timer);
                if (ok) resolve(); else reject(err);
            }
            function stopBridge() { try { sup.Stop(); } catch (e) { /* already stopped */ } }
            var timer = setTimeout(function () {
                stopBridge();
                finish(false, new Error(_('Unlocking administrative access timed out.')));
            }, 15000);
            sup.wait().then(function () {
                if (sup.Current === 'root' || sup.Current === 'init') { finish(true); return; }
                var bridges = Array.isArray(sup.Bridges) ? sup.Bridges : [];
                var bridge = bridges.indexOf('sudo') !== -1 ? 'sudo' : (bridges[0] || 'sudo');
                var prompted = false;
                sup.addEventListener('Prompt', function () {
                    if (prompted) {
                        stopBridge();
                        finish(false, new Error(_('The password was not accepted.')));
                        return;
                    }
                    prompted = true;
                    if (password) sup.Answer(password);
                    else { stopBridge(); finish(false, new Error(_('Enter your account password.'))); }
                });
                sup.Start(bridge).then(function () { finish(true); }, function (ex) { finish(false, ex); });
            }, function (ex) { finish(false, ex); });
        });
    }
    function ensureAdminUnlock() {
        var main = document.getElementById('mu-main');
        if (!main || !window.MU300 || window.MU300.state.admin !== false) return;
        var box = main.querySelector('.mu-danger-box');
        if (!box || document.getElementById('mu-admin-form')) return;
        box.textContent = _('Administrative access is off: unlock it below (your password is asked once).');
        var form = el('div', 'mu-actions mu-admin-form');
        form.id = 'mu-admin-form';
        var pw = el('input');
        pw.type = 'password';
        pw.id = 'mu-admin-password';
        pw.placeholder = _('Account password');
        pw.autocomplete = 'current-password';
        var btn = button(_('Unlock administrative access'), submit, 'mu-primary');
        btn.id = 'mu-admin-unlock';
        var err = note('', 'mu-error');
        err.id = 'mu-admin-error';
        err.hidden = true;
        form.appendChild(pw);
        form.appendChild(btn);
        box.parentNode.insertBefore(form, box.nextSibling);
        form.parentNode.insertBefore(err, form.nextSibling);
        function submit() {
            if (!pw.value) { err.textContent = _('Enter your account password.'); err.hidden = false; pw.focus(); return; }
            btn.disabled = true;
            err.hidden = true;
            unlockAdmin(pw.value).then(function () { window.location.reload(); }, function (ex) {
                btn.disabled = false;
                err.textContent = (ex && (ex.message || ex.problem)) || _('Could not unlock administrative access.');
                err.hidden = false;
            });
        }
        pw.addEventListener('keydown', function (e) { if (e.key === 'Enter') { e.preventDefault(); submit(); } });
    }
    setInterval(ensureAdminUnlock, 500);
}());
