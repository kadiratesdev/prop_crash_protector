fx_version 'cerulean'
game 'gta5'

name        'prop_crash_protector'
description 'Crash korelasyonuyla geçersiz prop saldırısı tespiti + Discord webhook'
author      'YourServer'
version     '2.0.0'

server_scripts {
    'config.lua',
    'server/sv_main.lua',
    'server/sv_client_handler.lua',
}

client_scripts {
    'config.lua',
    'client/cl_watcher.lua',
}
