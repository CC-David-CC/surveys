"""Rebuild a private Survey from the authenticated WebOS Files connection."""


def read_native_project(db, names, item, ordinal):
    model, = db.execute('SELECT webos_surveys.open_native(%s,%s,%s)', (names, item, ordinal)).fetchone()
    return model
