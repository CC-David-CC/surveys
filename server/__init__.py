"""Rebuild a private Survey from the authenticated WebOS Files connection."""


from webos_storage.policy import Denied
from webos_storage.team_projects import TEAM_FIELDS, dispatch_project


def read_native_project(db, names, item, ordinal):
    model, = db.execute('SELECT webos_surveys.open_native(%s,%s,%s)', (names, item, ordinal)).fetchone()
    return model


def dispatch(store, principal, request):
    operation = request.get('operation')
    if not isinstance(operation,str) or operation not in TEAM_FIELDS:
        raise Denied('Unknown Surveys team command')
    return dispatch_project(store,principal,request,app='surveys')
