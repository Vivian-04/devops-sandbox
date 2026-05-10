"""
A minimal Flask application that lives inside every sandbox environment.
It exposes a /health endpoint (required by the health poller) and a
root route that shows which environment it belongs to.
"""

import os
import time
from flask import Flask, jsonify

app = Flask(__name__)

# The platform injects these environment variables at container start.
# This is how the app knows which sandbox it belongs to.
ENV_ID   = os.environ.get("SANDBOX_ENV_ID", "unknown")
ENV_NAME = os.environ.get("SANDBOX_ENV_NAME", "unknown")
START_TIME = time.time()


@app.route("/")
def index():
    return jsonify({
        "message": f"Hello from sandbox environment '{ENV_NAME}'!",
        "env_id": ENV_ID,
        "uptime_seconds": round(time.time() - START_TIME, 2),
    })


@app.route("/health")
def health():
    """
    The health poller hits this endpoint every 30 seconds.
    Must return HTTP 200 when the app is alive.
    """
    return jsonify({
        "status": "ok",
        "env_id": ENV_ID,
        "uptime_seconds": round(time.time() - START_TIME, 2),
    }), 200


if __name__ == "__main__":
    # host="0.0.0.0" means accept connections from any IP.
    # Without this, Flask only listens on 127.0.0.1 (localhost inside the container)
    # and Docker/Nginx could never reach it.
    app.run(host="0.0.0.0", port=8080, debug=False)
