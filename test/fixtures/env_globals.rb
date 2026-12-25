ENV["RUBEAM_T_X"] = "1"
ENV["RUBEAM_T_Y"] ||= "2"
ENV["RUBEAM_T_Y"] ||= "3"
p ENV["RUBEAM_T_X"], ENV["RUBEAM_T_Y"]
ENV.delete("RUBEAM_T_X")
p ENV["RUBEAM_T_X"], `echo $RUBEAM_T_Y`
p $0 == __FILE__
$LOAD_PATH.unshift("/rubeam/t")
p $LOAD_PATH.first, $:.first
