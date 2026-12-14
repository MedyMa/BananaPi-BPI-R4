'use strict';
'require view';
'require rpc';
'require poll';

const getUsage = rpc.declare({ object:'router.status', method:'getNpuUsage', reject:true, nobatch:true });
const api = {};
async function readStatus() {
	const s=await api.status().catch(()=>null);
	if (s?.ok && s.mode==='normal') {
		const u=await getUsage().catch(()=>null);
		if (u?.schema===1 && u.available===true && u.unit==='mean_core_busy_percent' &&
		    u.coverage==='complete' && u.core_count===5 && Number.isInteger(u.percent_milli) &&
		    u.percent_milli>=0 && u.percent_milli<=100000) s.npu_milli=u.percent_milli;
	}
	return s;
}
for (const method of ['status','monitor','start','stop','lookup','add','del'])
	api[method] = rpc.declare({
		object: 'luci.dpdk', method, reject: true, nobatch: method !== 'status',
		params: method === 'monitor' ? ['source'] : method === 'lookup' ? ['mac'] : ['add','del'].includes(method) ? ['mac','port'] : []
	});

const modes = {
	normal: ['普通模式', '由系统处理网络流量，保留原有路由和硬件加速。'],
	monitor: ['旁路监测模式', '只采样所选接口可见的流量，每轮最多 2 秒或 65,536 帧。不保存报文，硬件卸载流量可能不可见。NPU 五核平均使用率达到 80% 时延长采样间隔。TOPS 回送仅统计返回 CPU 的隧道帧。'],
	isolated: ['独立网口模式', '仅在两个隔离网口之间做二层转发，绕过路由和防火墙。']
};
function help(title, description) {
	const tip=E('span',{class:'dp-tip',role:'tooltip'},[text(description)]);
	const button=E('button',{type:'button',class:'dp-info','aria-label':title,'aria-expanded':'false'},[icon('info')]);
	const host=E('span',{class:'dp-help'},[button,tip]);
	let pinned=false;
	const show=on=>{
		tip.hidden=!on;
		button.setAttribute('aria-expanded',String(on));
		if (on) {
			tip.style.left='0px';
			const box=tip.getBoundingClientRect(), outer=host.closest('.dp-page').getBoundingClientRect();
			tip.style.left=Math.min(0,outer.right-box.right-4)+'px';
		}
	};
	const close=()=>{pinned=false;show(false);};
	host.addEventListener('pointerenter',e=>{if(e.pointerType==='mouse') show(true);});
	host.addEventListener('pointerleave',()=>{if(!pinned) show(false);});
	button.addEventListener('focus',()=>{if(button.matches(':focus-visible')) show(true);});
	button.addEventListener('click',()=>{button.focus();pinned=!pinned;show(pinned);});
	button.addEventListener('blur',close);
	button.addEventListener('keydown',e=>{if(e.key==='Escape') close();});
	show(false);
	return {host, set:msg=>{tip.textContent=msg;button.setAttribute('aria-label',title+'。'+msg);}};
}
const names = ['r4lab0', 'r4lab1'];
const paths = {
	refresh: 'M20 11a8 8 0 1 0-2 6M20 4v7h-7',
	chip: 'M5 5h14v14H5z M9 9h6v6H9z M9 2v3m6-3v3M9 19v3m6-3v3M2 9h3m-3 6h3m14-6h3m-3 6h3',
	port: 'M3 4h18v13h-4v3H7v-3H3z M7.5 8v3m3-3v3m3-3v3m3-3v3',
	in: 'M12 3v13m-5-5 5 5 5-5M4 16v4h16v-4',
	out: 'M12 16V3M7 8l5-5 5 5M4 16v4h16v-4',
	play: 'M6 4v16l13-8z', stop: 'M5 5h14v14H5z',
	shield: 'M12 2l8 3v6c0 5-3 8-8 11-5-3-8-6-8-11V5z M8 12l3 3 5-6',
	scope: 'M2 12h5l3-8 4 16 3-8h5',
	info: 'M22 12a10 10 0 1 1-20 0 10 10 0 1 1 20 0M12 11v5m0-9v.3',
	filter: 'M2 4h20l-8 9v6l-4 2v-8z',
	find: 'M16 10a6 6 0 1 1-12 0 6 6 0 1 1 12 0m-2 4 6 6'
};
function svg(tag, attrs, parent) {
	const el = document.createElementNS('http://www.w3.org/2000/svg',tag);
	for (const key in attrs) el.setAttribute(key,attrs[key]);
	if (parent) parent.appendChild(el);
	return el;
}
function icon(name) {
	const el = svg('svg',{viewBox:'0 0 24 24',class:'dp-icon','aria-hidden':true});
	if (name === 'logo') {
		svg('path',{d:'M1 3h12l5 5-5 5H7l4-4H1z',fill:'#479aff',stroke:'none'},el);
		svg('path',{d:'M23 21H11l-5-5 5-5h6l-4 4h10z',fill:'#435bed',stroke:'none'},el);
	} else svg('path',{d:paths[name]},el);
	return el;
}
const div = (cls,children) => E('div',{class:cls},children);
const text = x => document.createTextNode(String(x));
const label = (str,cls='') => E('span',{class:cls},[text(str)]);
const num = n => n.toLocaleString('en-US',{maximumFractionDigits:1});
const valid = n => Number.isSafeInteger(n) && n >= 0;
function bytes(n) {
	if (!valid(n)) return '—';
	let unit = 0;
	while (n >= 1024 && unit < 5) { n /= 1024; unit++; }
	return num(n) + ' ' + ['B','KiB','MiB','GiB','TiB','PiB'][unit];
}
function rate(n) {
	return n == null ? '—' : n < 1 ? num(n * 1000) + ' kbps' :
		n >= 1000 ? (n / 1000).toFixed(2) + ' Gbps' : num(n) + ' Mbps';
}
function difference(a,b,dt,key) {
	if (!a || !b || !a.up || !b.up || a.name !== b.name || a.index !== b.index || !valid(a[key]) ||
	    !valid(b[key]) || b[key] < a[key] || !Number.isFinite(dt) || dt <= 0 || dt > 15000) return null;
	return (b[key]-a[key])*8/(dt*1000);
}

return view.extend({
	handleSave: null, handleSaveApply: null, handleReset: null,
	load: function() {
		const link = E('link',{rel:'stylesheet',href:L.resource('view/mtk/dpdk.css')+'?v=1.0-r5'});
		const ready = new Promise(resolve => { link.onload = link.onerror = () => resolve(); });
		document.head.appendChild(link);
		return Promise.all([readStatus(), ready]).then(r=>r[0]);
	},
	render: function(data) {
		const writable = L.hasViewPermission(), buttons = {}, commands = {};
		const notice = div('dp-feedback'), saved = div('dp-feedback');
		for (const node of [notice,saved]) node.setAttribute('role','status');
		let state = {}, allowed = {}, busy = false, serial = 0, history = [], range = 60;
		const mac = E('input',{placeholder:'02:00:00:00:00:01',maxlength:17,'aria-label':'MAC 地址',autocomplete:'off',spellcheck:false});
		const port = E('select',{'aria-label':'逻辑端口'},Array.from({length:11},(_,i)=>
			E('option',{value:String(i)},i ? 'LAN '+(i-1)+' · 位 '+i : 'WAN · 位 0')));
		const refreshBtn = E('button',{type:'button',title:'刷新状态','aria-label':'刷新状态',class:'dp-square',
			click:async()=>{refreshBtn.disabled=true;await refresh();refreshBtn.disabled=false;}},[icon('refresh')]);
		const headline = div('dp-status'), updated = label(''), totals = [E('strong'),E('strong')];
		const header = div('dp-hero',[
			div('dp-brand',[icon('logo'),div('',[E('h2',{},'DPDK'),E('small',{},'BPI-R4 · MT7988')])]),
			div('dp-numbers',[['in','接收速率'],['out','发送速率']].map(([glyph,title],i)=>
				div('dp-stat dp-c'+i,[icon(glyph),div('',[E('small',{},title),totals[i]])]))),
			div('dp-actions',[refreshBtn])
		]);
		const statusText = label(''), scope = div('dp-detail'), chart = div('dp-graph'), legend = div('dp-legend');
		const rows = div('dp-rows'), route = div('dp-counter');
		const npu = label('');
		const period = E('select',{'aria-label':'流量时间范围',change:()=>{range=Number(period.value);draw();}},
			[1,5].map(n=>E('option',{value:n*60},'近 '+n+' 分钟')));
		let dirty=false;
		const modeHelp=help('模式说明','');
		const select=E('select',{'aria-label':'模式',change:()=>{
			dirty=select.value!==state.mode;
			notice.textContent='';
			renderMode();
		}},Object.entries(modes).map(([value,[name]])=>E('option',{value},name)));
		const badge=label('','dp-current');
		const stats=div('dp-sample');
		const apply=E('button',{type:'button',class:'dp-primary',click:()=>{
			if (!busy && !apply.disabled) commands[apply.dataset.key]();
		}});
		headline.setAttribute('role','status');
		const modeBar=div('dp-modebar',[
			div('dp-runtime',[label('运行状态'),headline,badge]),
			div('dp-config',[div('dp-field',[label('模式'),modeHelp.host]),select,apply])
		]);
		const source=E('select',{'aria-label':'统计接口',change:()=>{
			history=[];
			update(state);
		}});
		function renderMode() {
			const target=select.value;
			const unknown=!state.ok || !['normal','isolated','monitor','conflict'].includes(state.mode);
			const stop=!!allowed.stop;
			const key=stop?'stop':target==='isolated'?'start':target==='monitor'?'monitor':'';
			const reason=unknown?'无法读取服务状态，请刷新重试。':!writable?'只有管理权限可以切换模式。':
				stop||!key?'':!state.engine?'转发程序不可用。':
				key==='monitor'&&!allowed.monitor?'请选择已连接的以太网接口，并检查 DMA 所有权。':
				key==='start'&&!allowed.start?'独占检查未通过，请核对隔离接口、MTU 和硬件加速状态。':'';
			modeHelp.set((modes[target]?.[1]||'')+(reason?' '+reason:''));
			select.disabled=busy||!writable||unknown||stop;
			source.disabled=busy||!source.options.length||state.mode==='monitor'||unknown;
			apply.dataset.key=key;
			apply.className=stop?'dp-danger':'dp-primary';
			apply.disabled=busy||!!reason||!allowed[key];
			apply.textContent=busy?'处理中':unknown?'状态未知':!writable?'只读':
				stop?'恢复普通模式':target==='normal'?'已应用':reason?'未就绪':
				key==='monitor'?'启动监测':'启动转发';
		}
		function draw() {
			const end = state.sampled;
			const points = history.filter(p=>p.t>=end-range*1000);
			const last = points[points.length-1];
			legend.replaceChildren(...["RX","TX"].map((name,i)=>div('dp-c'+i,[label(name,'dp-dot'),E('b',{},rate(last?.v[i]))])));
			chart.replaceChildren();
			if (!points.some(p=>p.v.some(n=>n!=null))) {
				chart.append(icon('scope'),label(!state.ok?'无法读取统计':!state.ports?.[source.value]?.up?
					'接口未连接': '等待下一次采样'));
				return;
			}
			const max = Math.max(0.2,...points.flatMap(p=>p.v));
			const ceiling = Math.ceil(max/Math.pow(10,Math.floor(Math.log10(max))))*Math.pow(10,Math.floor(Math.log10(max)));
			const plot = div('dp-plot'), axis = div('dp-axis');
			const graph = svg('svg',{viewBox:'0 0 500 128',preserveAspectRatio:'none','aria-hidden':true});
			for (let k=0;k<=2;k++) axis.append(label(num(ceiling*(2-k)/2)));
			for (let i=0;i<2;i++) {
				let line='', start=null, x=0;
				const group = svg('g',{class:'dp-c'+i},graph);
				const finish = ()=>{
					if (!line) return;
					svg('path',{d:line+' L'+x+' 128 H'+start+'Z',fill:'currentColor',opacity:'.09'},group);
					svg('path',{d:line,stroke:'currentColor','stroke-width':2,fill:'none','vector-effect':'non-scaling-stroke'},group);
					line='';
				};
				for (const p of points) {
					if (p.v[i]==null) {finish();continue;}
					x=500*(1-(end-p.t)/(range*1000));
					if (!line) start=x;
					const y=126-124*p.v[i]/ceiling;
					line+=(line?' L':'M')+x+' '+y;
					if (p===last) svg('circle',{cx:x,cy:y,r:3.6,fill:'currentColor'},group);
				}
				finish();
			}
			plot.append(graph);
			chart.append(div('dp-scale',[axis,plot]),div('dp-time',[label(range/60+' 分钟前'),label('现在')]));
		}
		function update(s) {
			const c=s?.ok?s:{}, all=c.ports||{};
			const ports=names.map(name=>all[name]);
			const online=c.running, filter=['available','full'].includes(c.npu);
			const blocks=Array.isArray(c.conflicts)?c.conflicts:['未核验'];
			const active=c.mode==='isolated'&&!blocks.length&&online&&ports.every(p=>p?.ready)&&c.uio;
			const monitoring=c.mode==='monitor';
			const known=['normal','monitor','isolated'].includes(c.mode);
			const warning=c.mode==='conflict'||(online&&!active);
			const current=!c.ok?'连接中断':c.mode==='conflict'?'服务冲突':known?modes[c.mode][0]:'状态未知';
			const isolated=select.querySelector('[value="isolated"]');
			isolated.disabled=isolated.hidden=!(online||(c.uio&&c.isolated&&ports.every(Boolean)));
			if (isolated.hidden && select.value==='isolated') dirty=false;
			const keys=['lan','wan','r4mirror0'].filter(k=>all[k]);
			if (online) keys.push(...names.filter(k=>all[k]));
			const last=source.value;
			const selected=monitoring?c.monitor?.source:last;
			const signature=JSON.stringify(keys.map(k=>[k,all[k].name]));
			if (source.dataset.signature!==signature) {
				source.replaceChildren(...keys.map(k=>E('option',{value:k},k===all[k].name?k:k.toUpperCase()+' · '+all[k].name)));
				source.dataset.signature=signature;
			}
			source.value=keys.includes(selected)?selected:monitoring?'':keys.find(k=>all[k].sample)||keys[0]||'';
			const key=source.value, p=all[key], old=state.ports?.[key];
			if (last!==key || !p || p.name!==old?.name || p.index!==old?.index) history=[];
			if (p && valid(c.sampled) && c.sampled!==state.sampled) {
				history.push({t:c.sampled,v:['rx','tx'].map(k=>difference(old,p,c.sampled-state.sampled,k))});
				history=history.filter(h=>h.t>=c.sampled-300000).slice(-301);
			}
			state=c;
			if (headline.textContent!==current) headline.textContent=current;
			headline.className='dp-status'+(warning?' dp-error':known?' dp-live':'');
			badge.textContent=!known?'':online?(active?'转发中':'转发异常'):monitoring?(c.monitor?'采样中':'等待采样'):'';
			if (known && (!dirty || select.value===c.mode)) {
				select.value=c.mode;
				dirty=false;
			}
			stats.hidden=!monitoring || !c.monitor?.stats || !p;
			stats.replaceChildren();
			if (!stats.hidden) {
				const m=c.monitor.stats;
				stats.append(label(p.name+' · '+m.duration_ms+' ms'+(m.limited?' · 已达上限':'')+(m.reduced?' · NPU 高负载，降低采样频率':'')),...['frames','bytes','ipv4','ipv6','arp','tagged'].map((key,i)=>
					label(['帧数','流量','IPv4','IPv6','ARP','VLAN'][i]+' '+(i===1?bytes(m[key]):valid(m[key])?num(m[key]):'—'))));
			}
			const delta=c.monitor?.stats?.tops_returns;
			if (!stats.hidden && valid(delta?.frames) && valid(delta?.bytes))
				stats.append(label('同期 TOPS 隧道回送 '+num(delta.frames)+' 帧 · '+bytes(delta.bytes)));
			updated.textContent=c.ok?'更新于 '+new Date().toLocaleTimeString('zh-CN',{hour12:false}):'刷新失败';
			for (let i=0;i<2;i++) totals[i].textContent=rate(history[history.length-1]?.v[i]);
			const desc = p=>!p?'—':p.up?'已连接':'未连接';
			statusText.textContent=desc(p);
			route.replaceChildren(...[['接收',p?.rx],['发送',p?.tx]].map(([k,v],i)=>
				div('dp-c'+i,[label(k),E('strong',{},bytes(v))])));
			scope.replaceChildren(...[['UIO',!c.ok?'—':c.uio?'已注册':'未就绪'],['HNAT',!c.ok?'—':c.hnat?'已加载':'未加载'],
				['NPU 使用率',valid(c.npu_milli)&&c.npu_milli<=100000?num(c.npu_milli/1000)+'%':'—']].map(([k,v])=>div('',[label(k),E('b',{},v)])));
			rows.replaceChildren(...Object.values(all).map(p=>div('dp-row',[
				div('dp-ident',[icon('port'),label(p.name)]),label(desc(p),p.up?'dp-good':''),
				label(p.mtu?String(p.mtu):'—'),label(bytes(p.rx),'dp-c0'),label(bytes(p.tx),'dp-c1')
			])));
			filterPanel.hidden=!filter;
			npu.textContent=c.npu==='full'?'表已满':'有空位';
			allowed={monitor:c.mode==='normal'&&c.engine&&p?.sample&&!blocks.includes('DMA'),
				start:c.mode==='normal'&&!blocks.length&&c.engine&&c.isolated&&c.uio&&ports.every(p=>p?.ready),
				stop:['monitor','isolated','conflict'].includes(c.mode),lookup:filter,add:filter&&c.mode==='normal'&&blocks.every(b=>b==='NPU'),
				del:filter&&c.mode==='normal'&&blocks.every(b=>b==='NPU')};
			for (const [k,b] of Object.entries(buttons))
				b.disabled=busy||!c.ok||!allowed[k]||(!writable&&k!=='lookup');
			renderMode();
			mac.disabled=busy||!filter;
			port.disabled=busy||!filter||!writable;
			draw();
		}
		async function refresh() {
			const id=++serial;
			const next=await readStatus();
			if (serial===id) update(next);
		}
		function action(key,title,target,glyph,cls='',confirm) {
			const perform=async()=>{
				if (busy || !state.ok || !allowed[key] || (!writable && key!=='lookup')) return;
				const args=key==='monitor'?[source.value]:[];
				if (target===saved) {
					const addr=mac.value.trim().toLowerCase();
					if (!/^(?:[a-f0-9]{2}:){5}[a-f0-9]{2}$/.test(addr) || addr==='00:00:00:00:00:00') {
						target.textContent='请输入有效的 MAC 地址。';return;
					}
					args.push(addr);
					if (key!=='lookup') args.push(Number(port.value));
				}
				if (confirm && !window.confirm(confirm+(args.length?'\n'+args.join(' · 逻辑位 '):''))) return;
				busy=true;serial++;renderMode();
				for (const b of Object.values(buttons)) b.disabled=true;
				mac.disabled=port.disabled=true;
				target.textContent='正在执行…';
				try {
					const r=await api[key](...args);
					if (!r?.ok) throw new Error(r?.error);
					switch(key) {
					case 'lookup': target.textContent=args[0]+' · '+r.result;break;
					case 'add': case 'del':
						target.textContent=(key==='add'?'已添加':'已删除')+'并回读驱动表 · '+args[0]+' · 位 '+args[1];break;
					default: dirty=false;target.textContent='';
					}
				} catch(e) {
					target.textContent=e.message==='busy'?'已有操作正在执行，请稍后再试。':e.message==='timeout'?'请求超时，请刷新核对状态。':
						key==='lookup'?'未找到条目或查询失败。':'操作失败，请检查接口、权限和系统日志。';
				} finally {busy=false;await refresh();}
			};
			if (!title) { commands[key]=perform;return; }
			return buttons[key]=E('button',{type:'button',class:cls,click:perform},glyph?[icon(glyph),text(title)]:[text(title)]);
		}
		const topology=div('dp-card dp-block',[div('dp-head',[E('h3',{},'统计接口'),statusText]),source,route,scope]);
		const traffic=div('dp-card dp-block',[div('dp-head',[E('h3',{},['接口速率 · Mbps',help('统计范围','根据所选接口的接收和发送字节增量计算，不叠加 LAN 和 WAN。').host]),period]),legend,chart]);
		const filter=div('dp-filter',[
			div('dp-head',[E('h3',{},[icon('filter'),text('NPU MAC 过滤'),help('规则说明','逻辑位与机身端口编号可能不同。规则在停止转发后保留，回读结果来自驱动表。').host]),npu]),
			div('dp-fields',[E('label',{},['MAC 地址',mac]),E('label',{},['逻辑端口',port]),
				div('dp-controls',[action('lookup','查询',saved,'find'),action('add','添加',saved,null,'dp-primary','确认写入该 MAC 的端口位？'),
					action('del','删除',saved,null,'dp-danger','确认删除该 MAC 的端口位？')])]),
			saved
		]);
		action('start',null,notice,null,'','转发将绕过路由和防火墙，确认两个接口已隔离且无二层环路？');
		action('monitor',null,notice);
		action('stop',null,notice,null,'','确认停止当前 DPDK 服务，恢复普通模式？');
		const table=div('dp-table',[div('dp-row dp-thead',['接口','链路状态','MTU','接收总量','发送总量'].map(t=>label(t))),rows]);
		const filterPanel=div('dp-card dp-block',[filter]);
		const page=div('dp-page',[div('dp-card dp-summary',[header,modeBar,notice,stats]),div('dp-grid',[topology,traffic]),
			div('dp-card dp-block',[div('dp-head',[E('h3',{},'接口状态'),updated]),table]),filterPanel]);
		update(data);
		poll.add(refresh,5);
		return page;
	}
});
