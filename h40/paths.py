"""Where everything lives. Override with environment variables if the workspace moves."""
import os
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__))).replace('\\', '/')
WORKSPACE = os.environ.get('H40_WORKSPACE', os.path.dirname(os.path.dirname(ROOT))).replace('\\', '/')
SOURCE = os.environ.get('H40_SOURCE', WORKSPACE + '/game-data/source')
GAME = os.environ.get('H40_GAME', 'D:/Steam/steamapps/common/Warhammer 40,000 DARKTIDE')
DTMT = WORKSPACE + '/tools/dtmt/master-6d296a5/dtmt.exe'
DATA = ROOT + '/data'
# everything written while running (bench cache, results, temporary files) goes to the workspace's own folder when it has one
WORK = os.environ.get('H40_WORK', WORKSPACE + '/h40sim-work' if os.path.isdir(WORKSPACE + '/h40sim-work') else ROOT + '/work').replace('\\', '/')
TMP, RESULTS, POLICY = WORK + '/tmp', WORK + '/results', WORK + '/policy'
LUA = ROOT + '/h40/lua'
USER = os.path.join(os.environ.get('APPDATA', ''), 'Fatshark', 'Darktide').replace('\\', '/')
