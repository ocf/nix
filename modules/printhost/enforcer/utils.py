import pickle
import re
import sys
import random
from datetime import datetime
from syslog import syslog
from typing import NamedTuple

import cups
import ocflib.printing.quota as quota
import requests
from messages import *
from ocflib.misc.mail import send_mail_user
from pypdf import PdfReader

MYSQL_PASSWORD_FILE = "@mysqlPasswordFile@"
WAYOUT_PASSWORD_FILE = "@wayoutPasswordFile@"

# CUPS backend exit codes
CUPS_BACKEND_OK = 0
CUPS_BACKEND_FAILED = 1  # retry job
CUPS_BACKEND_CANCEL = 5  # cancel job, don't retry

WAYOUT_APP_NAME = "Printer"
WAYOUT_PORT = 6767

LETTER_SIZES = {"Letter", "279x215mm", "215x279mm", "279x216mm", "216x279mm"}


class Job(NamedTuple):
    id: int = 0
    user: str = ""
    document_title: str = ""
    printer_name: str = ""
    printer_uri: str = ""
    data_file: str = ""
    job_size: str = ""
    time: datetime = datetime.min
    pages: int = 0
    hostname: str = ""
    page_size: str = ""
    copies: int = 0
    color: bool = False
    uuid: str = ""


def page_count(job: Job):
    """Read the page count and copies from the pdf"""

    pages = len(PdfReader(job.data_file).pages)
    copies = job.copies

    total_sides = pages * copies
    if total_sides <= 0:
        syslog(f"failed to get document sides (pages={pages}, copies={copies})")
        sys.exit(CUPS_BACKEND_CANCEL)
    return total_sides


def page_size(job: Job):  # TODO rewrite
    """Read the page size from PostScript %%PageMedia: or %%DocumentMedia: comments."""

    path = job.data_file
    with open(path, "rb") as f:
        header_chunk = f.read(4096)
    if b"%!" not in header_chunk:
        return None
    with open(path, "r", errors="ignore") as f:
        lines = f.readlines()
    candidates = lines[:20] + lines[-20:]
    for line in candidates:
        if line.startswith("%%PageMedia:"):
            return line.split()[1] if len(line.split()) > 1 else None
        if line.startswith("%%DocumentMedia:"):
            return line.split()[1] if len(line.split()) > 1 else None
    return None


def send_printer_mail(message: Message, job: Job, quo: quota.UserQuota | None):
    send_mail_user(job.user, message.subject, message.body)


def get_hostname(job: Job):
    conn = cups.Connection()
    job_attrs = conn.getJobAttributes(
        job.id, requested_attributes=["job-originating-host-name"]
    )
    return job_attrs.get("job-originating-host-name")


def send_notification(
    wayout_pass, job: Job, message: Message
):
    try:
        if job.hostname == "":
            syslog(f"ERROR: no hostname found for job id: {job.id}")
            return
        url = "http://" + job.hostname + ":" + str(WAYOUT_PORT) + "/notify"
        data = {
            "summary": message.subject,
            "body": message.body,
            "app_name": WAYOUT_APP_NAME,
        }
        headers = {"Authorization": wayout_pass, "Content-Type": "application/json"}
        _ = requests.post(url=url, json=data, headers=headers, timeout=5)
    except Exception as e:
        syslog("Exception: " + str(e))


def notify_user(
    wayout_pass, job: Job, quo: quota.UserQuota | None, reason: MessagePair
):
    if reason.message:
        message = format_email(job, quo, reason.message)
        send_mail_user(job.user, message.subject, message.body)

    send_notification(
        wayout_pass, job, format_message(job, reason.notification)
    )


def cancel_job(
    conn, wayout_pass, job: Job, quo: quota.UserQuota | None, reason: MessagePair
):
    conn.cancelJob(job.id) # cancel first in case notifying throws errors
    notify_user(wayout_pass, job, quo, reason)
    sys.exit()


def format_message(job: Job, message: Message):
    if quo:
        quo_args = {
            daily_pages: quo.daily,
            semester_pages: quo.semesterly,
            color_pages: quo.color,
        }

    body = message.body.format(
        user=job.user,
        time=job.time,
        doc_name=job.document_title,
        document=job.document_title,
        printer=job.printer_name,
        pages=job.pages,
        daily_quota=quota.daily_quota(),
        semester_quota=quota.SEMESTERLY_QUOTA,
        color_quota=quota.COLOR_QUOTA,
        **quo_args
    )

    return Message(subject=message.subject, body=body)

def format_email(job: Job, quo: quota.UserQuota, message: Message):
    body = message.body.format(
        user=job.user,
        time=job.time,
        doc_name=job.document_title,
        document=job.document_title,
        printer=job.printer_name,
        pages=job.pages,
        daily_quota=quota.daily_quota(),
        semester_quota=quota.SEMESTERLY_QUOTA,
        color_quota=quota.COLOR_QUOTA,
        daily_pages: quo.daily,
        semester_pages: quo.semesterly,
        color_pages: quo.color,
    )

    return Message(subject=message.subject, body=body)



def add_db_job(c, job: Job):
    quota.add_job(
        c,
        quota.Job(
            user=job.user,
            time=job.time,
            pages=job.pages,
            queue=job.printer_name,
            printer=job.printer_name,
            doc_name=job.document_title,
            filesize=job.job_size,
        ),
    )


def save_pending_job_data(job_data, job):
    job_data[job.uuid] = job


def get_pending_job_data(job_data, job):
    return job_data.get(job.uuid)



ALLOW_BW_ON_COLOR = True
ERROR_REGEX = re.compile(r"-error$")
# return a weight for load balancing
# printers with a weight == 0 will not be chosen
def get_printer_weight(name, attrs, job: Job):
    weight = 1.0

    accepting = attrs.get("printer-is-accepting-jobs", True)
    state = attrs.get("printer-state")

    state_reasons = attrs.get("printer-state-reasons") or []
    if isinstance(state_reasons, str):
        state_reasons = [state_reasons]

    ptype = attrs.get("printer-type", 0)
    is_color = bool(ptype & cups.CUPS_PRINTER_COLOR)

    if job.color and not is_color:
        return 0.0

    if not job.color and is_color:
        if ALLOW_BW_ON_COLOR:
            weight *= 0.5
        else:
            return 0.0

    if state == cups.IPP_PRINTER_STOPPED or not accepting:
        return 0.0

    for r in state_reasons:
        if ERROR_REGEX.search(r) or r in {"stopped", "paused", "offline-report"}:
            return 0.0

    if ("cups-waiting-for-job-completed" in state_reasons) or (state == cups.IPP_PRINTER_PROCESSING):
        weight *= 0.5

    return weight


def choose_weighted_printer(conn, job: Job):
    printers = conn.getPrinters()
    names = []
    weights = []

    for name, attrs in printers.items():
        if name == "OCF":
            continue

        w = get_printer_weight(name, attrs, job)
        if w > 0:
            names.append(name)
            weights.append(w)

    # all printers offline
    if not names:
        return None

    return random.choices(names, weights=weights, k=1)[0]

