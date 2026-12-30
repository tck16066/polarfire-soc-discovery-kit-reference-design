# Camera status — Milestone 1 first-light observation block (cam_en hard-tie
# on Y14, LED3 sticky link indicator, LED4 ~1 Hz frame heartbeat).
# Plain IO core (no bus interface): create_hdl_core only, no hdl_core_add_bif.
create_hdl_core -file {hdl/camera_status.v} -module {camera_status} -library {work} -package {}