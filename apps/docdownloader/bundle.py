"""Bundle Doc. Downloader into index.lua (gamekit + Offline Map's fold.lua + src/*.lua + src/main.lua).

  python apps/docdownloader/bundle.py
"""
import os, sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(HERE)), 'tools', 'gamekit'))
import bundle  # noqa: E402

if __name__ == '__main__':
    bundle.bundle(HERE, extra=('apps/offlinemap/src/fold.lua',))
