# build context is the repo root (the logo is shared with the dashboard): docker compose does that
FROM python:3.12-slim
WORKDIR /app
COPY streamlit/requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
COPY streamlit/app.py streamlit/iris_bi.py ./
COPY streamlit/.streamlit .streamlit
COPY web/img/logo.png .
EXPOSE 8501
CMD ["streamlit", "run", "app.py", "--server.port=8501", "--server.address=0.0.0.0"]
