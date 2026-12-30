# cam_io_swap - runtime J11 polarity/lane-order swap (M1 debug: ctrl = mbx3[3:0]).
# Plain IO core (no bus interface): create_hdl_core only, no hdl_core_add_bif.
create_hdl_core -file {hdl/cam_io_swap.v} -module {cam_io_swap} -library {work} -package {}
