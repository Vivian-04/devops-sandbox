FROM python:3.11-slim

WORKDIR /app

COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

COPY app.py .

# Documents that this container listens on 8080.
# Does NOT actually open a port — that's done at runtime.
EXPOSE 8080

CMD ["python", "app.py"]
