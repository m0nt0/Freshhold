import os

# demo defaults: set SUPERSET_SECRET_KEY for anything beyond a local demo
SECRET_KEY = os.environ.get("SUPERSET_SECRET_KEY", "freshhold-demo-secret-key-change-me")
SQLALCHEMY_DATABASE_URI = "sqlite:////app/superset_home/superset.db"

# sqlalchemy-iris 0.20 targets SQLAlchemy 2.0 (import_dbapi); Superset 4.1 runs SQLAlchemy 1.4, which asks dialect.dbapi(): point it at the same driver module
from sqlalchemy_iris.base import IRISDialect
from sqlalchemy_iris.intersystems import dbapi as _iris_dbapi

IRISDialect.dbapi = classmethod(lambda cls: _iris_dbapi)

# the same release reads "hostname" in connect() but passes "host" from the URL (it would dial localhost): pass both
from sqlalchemy_iris.intersystems import IRISDialect_intersystems

_args = IRISDialect_intersystems.create_connect_args


def _create_connect_args(self, url):
    a, opts = _args(self, url)
    opts["hostname"] = opts["host"]
    return a, opts


IRISDialect_intersystems.create_connect_args = _create_connect_args


def FLASK_APP_MUTATOR(app):
    # Superset 4.1 cannot parse IRIS's "SELECT TOP n" when it builds the dataset's select-star preview: skip that preview, nothing else uses it
    from superset.db_engine_specs.base import BaseEngineSpec

    _star = BaseEngineSpec.select_star.__func__

    def select_star(cls, *a, **k):
        try:
            return _star(cls, *a, **k)
        except Exception:
            return ""

    BaseEngineSpec.select_star = classmethod(select_star)
