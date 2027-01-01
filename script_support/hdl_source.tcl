#Importing and Linking all the HDL source files used in the design
import_files -library work -hdl_source hdl/apb_arbiter.v
import_files -library work -hdl_source hdl/APB_PASS_THROUGH.v
import_files -library work -hdl_source hdl/counter_axi_slave.v
import_files -library work -hdl_source hdl/debug_slave.v
import_files -library work -hdl_source hdl/camera_status.v
import_files -library work -hdl_source hdl/frame_writer.v
import_files -library work -hdl_source hdl/frame_writer_m2.v
import_files -library work -hdl_source hdl/capture_cdc.v
import_files -library work -hdl_source hdl/capture_cdc_raw10.v
import_files -library work -hdl_source hdl/capture_packer.v
import_files -library work -hdl_source hdl/capture_obs.v
