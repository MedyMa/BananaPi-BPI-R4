sources = files('main.c', 'pmd.c', 'filter.c')
deps = ['ethdev', 'bus_vdev', 'net_af_packet']
cflags += ['-DALLOW_INTERNAL_API']
includes += include_directories('../../drivers/bus/vdev', '../../lib/ethdev')
