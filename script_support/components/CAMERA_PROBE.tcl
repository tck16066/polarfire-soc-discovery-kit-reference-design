# Camera probe — SCCB ACK probe for IMX477/RPi HQ camera bring-up.
# Plain IO core (no bus interface): create_hdl_core only, no hdl_core_add_bif.
create_hdl_core -file {hdl/camera_probe.v} -module {camera_probe} -library {work} -package {}
