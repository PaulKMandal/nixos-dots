"""Keeps one request open through llama-swap while ComfyUI is drawing.

llama-swap ignores the connection of an open tab, or else that tab would keep every other model
waiting. Without this it would then also stop ComfyUI halfway through a picture.
"""
import asyncio
import os
import threading
import time
import urllib.request

from aiohttp import web
from server import PromptServer

SWAP = os.environ.get("SWAP_URL")
NODE_CLASS_MAPPINGS = {}


def busy():
    return PromptServer.instance.prompt_queue.get_tasks_remaining() > 0


@PromptServer.instance.routes.get("/hold")
async def hold(request):
    while busy():
        await asyncio.sleep(0.5)
    return web.Response(text="idle")


def follow():
    while True:
        time.sleep(0.3)
        try:
            if busy():
                urllib.request.urlopen(f"{SWAP}/comfyui/api/hold", timeout=86400).read()
        except Exception:
            time.sleep(1)


if SWAP:
    threading.Thread(target=follow, daemon=True).start()
