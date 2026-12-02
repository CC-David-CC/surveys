"""Survey commands use the authenticated WebOS Files connection."""
import base64
import re
from uuid import UUID

from webos_storage.policy import Denied, exact
from webos_storage.team_projects import TEAM_CATALOG_FIELDS, TEAM_FIELDS, dispatch_project


MAX_PROJECT_BYTES = 128 * 1024 * 1024
PROJECT_FIELDS = {
    'project-list': ('after',),
    'project-open': ('project', 'expectedRevision'),
    'project-save': ('project', 'title', 'expectedRevision', 'data'),
}


def read_native_project(db, names, item, ordinal):
    model, = db.execute('SELECT webos_surveys.open_native(%s,%s,%s)', (names, item, ordinal)).fetchone()
    return model


def identifier(value):
    if isinstance(value, str):
        try:
            if str(UUID(value)) == value:
                return value
        except ValueError:
            pass
    raise Denied('Expected a WebOS project identifier')


def receipt(row):
    item, title, revision, digest, size = row[:5]
    return {'id': str(item), 'title': title, 'acceptedRevision': revision, 'sha256': digest, 'bytes': size}


def project_request(store, principal, request):
    operation = request['operation']
    exact(request, ('resource', 'operation', *PROJECT_FIELDS[operation]))
    if operation == 'project-list':
        after = request['after']
        with store.tree(principal) as db:
            rows = db.execute('SELECT * FROM webos_surveys.list_projects(%s)',
                              (None if after is None else identifier(after),)).fetchall()
        return {'projects': [receipt(row) for row in rows[:64]], 'next': str(rows[63][0]) if len(rows) > 64 else None}

    project, expected = identifier(request['project']), request['expectedRevision']
    if expected is not None and (not isinstance(expected, str) or
                                 not re.fullmatch(re.escape(project) + r'\.[1-9][0-9]{0,18}', expected)):
        raise Denied('Expected an accepted survey revision')
    if operation == 'project-open':
        with store.tree(principal) as db:
            row = db.execute('SELECT * FROM webos_surveys.open_project(%s,%s)', (project, expected)).fetchone()
        return {**receipt(row), 'data': base64.b64encode(row[5]).decode('ascii')}

    title, encoded = request['title'], request['data']
    if not isinstance(title, str) or title != title.strip() or not 1 <= len(title) <= 120:
        raise Denied('Expected a survey project name')
    if not isinstance(encoded, str) or not 0 < len(encoded) <= 4 * ((MAX_PROJECT_BYTES + 2) // 3):
        raise Denied('Expected a bounded survey project')
    try:
        data = base64.b64decode(encoded, validate=True)
    except ValueError:
        raise Denied('Invalid survey project encoding') from None
    with store.mutation(principal) as db:
        row = db.execute('SELECT * FROM webos_surveys.save_project(%s,%s,%s,%s)', (project, title, expected, data)).fetchone()
    return receipt(row)


def dispatch(store, principal, request):
    operation = request.get('operation')
    if request.get('resource') != 'surveys' or not isinstance(operation, str):
        raise Denied('Expected a Surveys command')
    if operation in PROJECT_FIELDS:
        return project_request(store, principal, request)
    if operation in TEAM_FIELDS or operation in TEAM_CATALOG_FIELDS:
        return dispatch_project(store, principal, request, app='surveys', catalog_projects=True)
    raise Denied('Unknown Surveys command')
