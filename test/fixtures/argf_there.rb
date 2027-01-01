# ARGF is there, as the csv gem asks when it's loaded
p ARGF, ARGF.object_id == ARGF.object_id, ARGF.respond_to?(:gets)
