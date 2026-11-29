"""Bundle RSS into index.lua: src/main.lua with the other src/*.lua (feeds.lua, library.lua) and the
shared AI and offline modules (tools/gamekit/ai.lua, aiui.lua, offline.lua), through tools/gamekit/bundle_reader.py.

  python apps/rss/bundle.py
"""
import os, sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(HERE)), 'tools', 'gamekit'))
import bundle_reader  # noqa: E402

if __name__ == '__main__':
    bundle_reader.bundle(HERE, shared=bundle_reader.OFFLINE + bundle_reader.HIGHLIGHTS + bundle_reader.LINKS)
