# Run inside each synthesis worker. Parent-process parameters are not inherited
# by launch_runs workers; four helper processes exhausted this 16 GiB host.
set_param general.maxThreads 1
set_param synth.maxThreads 1
puts "LINUX_SYNTHESIS_THREADS general=[get_param general.maxThreads] synth=[get_param synth.maxThreads]"
