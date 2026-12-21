ENV["CORUNDUM_T_X"] = "1"
ENV["CORUNDUM_T_Y"] ||= "2"
ENV["CORUNDUM_T_Y"] ||= "3"
p ENV["CORUNDUM_T_X"], ENV["CORUNDUM_T_Y"]
ENV.delete("CORUNDUM_T_X")
p ENV["CORUNDUM_T_X"], `echo $CORUNDUM_T_Y`
p $0 == __FILE__
$LOAD_PATH.unshift("/corundum/t")
p $LOAD_PATH.first, $:.first
