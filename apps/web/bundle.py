"""Bundle Web into index.lua: tools/gamekit/gamekit.lua, the shared AI, picture, highlight and link
modules, and src/*.lua (the engines and store.lua as modules; main.lua last).

  python apps/web/bundle.py
"""
import os, sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(HERE)), 'tools', 'gamekit'))
import bundle  # noqa: E402

if __name__ == '__main__':
    bundle.bundle(HERE, shared=('ai', 'imgview', 'highlights', 'links'))
