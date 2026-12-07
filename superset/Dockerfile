# Apache Superset + the InterSystems IRIS SQLAlchemy dialect (MIT)
FROM apache/superset:4.1.2
USER root
RUN pip install --no-cache-dir sqlalchemy-iris==0.20.0
COPY superset_config.py /app/pythonpath/superset_config.py
COPY entrypoint.sh provision.py /app/freshhold/
RUN chmod +x /app/freshhold/entrypoint.sh
USER superset
ENTRYPOINT ["/app/freshhold/entrypoint.sh"]
