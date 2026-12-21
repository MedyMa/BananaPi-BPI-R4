// Run with the production cpuSample() extracted from the patched feed.
function check(name, expected, row, now) {
	let got = cpuSample(row, now);
	if (got.state != expected[0] || got.cpuusage !== expected[1] || got.age_ms !== expected[2])
		die(sprintf("FAIL %s %J vs %J", name, got, expected));
	print("PASS ", name, " ", got, "\n");
}
let a = 'cpu  10 0 2 100 10 0 0 0 0 0';
check('cold', ['warming'], a, 0);
check('short', ['warming'], a, 249);
check('real zero', ['fresh','0%',0], 'cpu 10 0 2 110 10 0 0 0 0 0', 250);
check('concurrent read', ['cached','0%',0], a, 250);
check('guest not counted twice', ['fresh','50%',0], 'cpu 20 0 2 120 10 0 0 0 8 0', 600);
check('full', ['fresh','100%',0], 'cpu 20 1 3 120 10 2 3 4', 950);
check('empty', ['unavailable','100%',50], null, 1000);
check('bad', ['unavailable','100%',51], 'cpu 1 2 3 4 x 6 7 8', 1001);
check('core only', ['unavailable','100%',52], 'cpu0 1 2 3 4 5 6 7 8', 1002);
check('frozen', ['unavailable','100%',350], 'cpu 20 1 3 120 10 2 3 4', 1300);
check('last valid', ['unavailable','100%',7999], '',8949);
check('expired', ['unavailable'], '',8950);
check('counter reset', ['warming'], a,9300);
check('clock reset', ['warming'], a,1);
check('gap', ['warming'], a,15002);
check('nonzero', ['fresh','<1%',0], 'cpu 11 0 2 1100 10 0 0 0',15352);
check('not saturated', ['fresh','>99%',0], 'cpu 1011 0 2 1101 10 0 0 0',15702);
// Linux aggregate format, including guest fields. BusyBox top uses 100 - idle.
check('io baseline', ['warming'], 'cpu  234 1 45 12000 78 0 16 0 0 0\n', 32000);
check('70 idle 30 io', ['fresh','30%',0], 'cpu  234 1 45 12070 108 0 16 0 0 0\n', 33000);
check('only io', ['fresh','100%',0], 'cpu  234 1 45 12070 208 0 16 0 0 0\n', 34000);
check('io regresses', ['warming'], 'cpu  234 1 45 12170 207 0 16 0 0 0\n', 35000);
check('after io reset', ['fresh','0%',0], 'cpu  234 1 45 12270 207 0 16 0 0 0\n', 36000);
