# Corundum: `service: Disk` in config/storage.yml requires the service by its
# name at run time; a program's files are compiled with it, so the ones that
# need no gem are loaded here.
require "active_storage/service/disk_service"
require "active_storage/service/mirror_service"
