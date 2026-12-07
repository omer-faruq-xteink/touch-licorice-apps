"""Bundle AI Chat into index.lua: tools/gamekit/gamekit.lua, the readers' AI modules
(tools/gamekit/ai.lua, aiui.lua) and src/*.lua.

  python apps/aichat/bundle.py
"""
import os, sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(HERE)), 'tools', 'gamekit'))
import bundle  # noqa: E402

if __name__ == '__main__':
    bundle.bundle(HERE, shared=('ai', 'aiui'))
