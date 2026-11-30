"""
LMS Media & Asset Generator Service.
Produces high-resolution PNG educational thumbnails & diagrams (Pillow),
multi-page PDF study notes & worksheets (ReportLab), and WAV audio lessons
so every seeded and downloaded LMS asset works 100% locally with zero broken links.
"""

from __future__ import annotations

import io
import math
import struct
import wave
from functools import lru_cache
from typing import Tuple

from PIL import Image, ImageDraw, ImageFont
from reportlab.lib import colors
from reportlab.lib.pagesizes import A4
from reportlab.lib.styles import ParagraphStyle, getSampleStyleSheet
from reportlab.platypus import Paragraph, SimpleDocTemplate, Spacer, Table, TableStyle


def _load_font(size: int, bold: bool = False):
    candidates = [
        "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf" if bold else "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",
        "arialbd.ttf" if bold else "arial.ttf",
    ]
    for path in candidates:
        try:
            return ImageFont.truetype(path, size)
        except Exception:
            continue
    return ImageFont.load_default()


def _gradient_bg(w: int, h: int, top: Tuple[int, int, int], bottom: Tuple[int, int, int]) -> Image.Image:
    img = Image.new("RGB", (w, h), top)
    draw = ImageDraw.Draw(img)
    for y in range(h):
        t = y / max(1, h - 1)
        r = int(top[0] * (1 - t) + bottom[0] * t)
        g = int(top[1] * (1 - t) + bottom[1] * t)
        b = int(top[2] * (1 - t) + bottom[2] * t)
        draw.line([(0, y), (w, y)], fill=(r, g, b))
    return img


@lru_cache(maxsize=32)
def generate_lms_image_png(slug: str) -> bytes:
    """Render crisp domain-accurate PNG thumbnails and labeled biology/STEM diagrams."""
    clean = slug.replace(".png", "").lower().strip()
    w, h = 800, 480

    if clean == "lungs_respiratory":
        img = _gradient_bg(w, h, (11, 27, 68), (22, 78, 145))
        d = ImageDraw.Draw(img)
        # Trachea & rings
        d.rounded_rectangle([375, 45, 425, 200], radius=16, fill=(224, 242, 254), outline=(125, 211, 252), width=3)
        for y in range(62, 185, 18):
            d.line([(380, y), (420, y)], fill=(56, 189, 248), width=4)
        # Left & Right Lungs
        d.ellipse([185, 155, 385, 395], fill=(244, 114, 182), outline=(251, 207, 232), width=4)
        d.ellipse([415, 155, 615, 395], fill=(236, 72, 153), outline=(251, 207, 232), width=4)
        # Bronchi branches
        d.line([(395, 195), (295, 265), (245, 325)], fill=(254, 240, 138), width=8)
        d.line([(405, 195), (505, 265), (555, 325)], fill=(254, 240, 138), width=8)
        # Diaphragm arch
        d.arc([165, 365, 635, 470], start=185, end=355, fill=(251, 146, 60), width=12)
        f_lbl = _load_font(22, True)
        labels = [
            (465, 55, "Trachea", (425, 85)),
            (465, 110, "Bronchi", (465, 225)),
            (45, 205, "Right Lung", (220, 235)),
            (635, 215, "Left Lung", (585, 240)),
            (595, 330, "Alveoli", (545, 325)),
            (605, 405, "Diaphragm", (520, 395)),
        ]
        for lx, ly, text, ptr in labels:
            d.line([(lx + 20, ly + 14), ptr], fill=(226, 232, 240), width=2)
            d.rounded_rectangle([lx - 8, ly - 4, lx + 140, ly + 30], radius=8, fill=(255, 255, 255), outline=(148, 163, 184), width=2)
            d.text((lx + 2, ly + 2), text, fill=(15, 23, 42), font=f_lbl)

    elif clean == "alveoli_exchange":
        img = _gradient_bg(w, h, (240, 249, 255), (219, 234, 254))
        d = ImageDraw.Draw(img)
        # Bronchiole stem & grape-like alveolar sacs
        d.line([(400, 30), (340, 140), (260, 210)], fill=(244, 114, 182), width=22)
        d.line([(360, 135), (490, 215)], fill=(244, 114, 182), width=20)
        sacs = [(230, 235), (295, 245), (255, 300), (320, 310), (470, 235), (535, 245), (505, 305)]
        for sx, sy in sacs:
            d.ellipse([sx - 44, sy - 44, sx + 44, sy + 44], fill=(251, 146, 170), outline=(190, 24, 93), width=4)
        # Capillary network (blue + red)
        d.arc([165, 195, 595, 395], start=10, end=175, fill=(37, 99, 235), width=10)
        d.arc([180, 175, 580, 375], start=190, end=350, fill=(220, 38, 38), width=10)
        f_title = _load_font(26, True)
        f_sub = _load_font(20, False)
        d.rounded_rectangle([540, 60, 760, 155], radius=14, fill=(255, 255, 255), outline=(37, 99, 235), width=3)
        d.text((560, 75), "Alveoli Gas Exchange", fill=(15, 23, 42), font=f_title)
        d.text((560, 112), "O2 -> Blood | CO2 -> Air", fill=(37, 99, 235), font=f_sub)

    elif clean == "breathing_mechanism":
        img = _gradient_bg(w, h, (15, 23, 42), (30, 64, 175))
        d = ImageDraw.Draw(img)
        f_h = _load_font(30, True)
        f_b = _load_font(22, False)
        # Lungs glowing outline
        d.ellipse([240, 120, 390, 340], fill=(14, 165, 233), outline=(186, 230, 253), width=4)
        d.ellipse([410, 120, 560, 340], fill=(14, 165, 233), outline=(186, 230, 253), width=4)
        d.rounded_rectangle([386, 55, 414, 155], radius=10, fill=(224, 242, 254))
        d.arc([220, 325, 580, 420], start=185, end=355, fill=(251, 146, 60), width=14)
        d.text((50, 36), "Mechanism of Breathing", fill=(255, 255, 255), font=f_h)
        d.text((50, 82), "Inhalation & Diaphragm Mechanics", fill=(147, 197, 253), font=f_b)
        d.rounded_rectangle([40, 385, 365, 445], radius=12, fill=(30, 41, 59), outline=(56, 189, 248), width=2)
        d.text((60, 402), "Ribs UP & OUT  |  Diaphragm DOWN", fill=(224, 242, 254), font=f_b)

    elif clean == "biology_dna":
        img = _gradient_bg(w, h, (9, 20, 56), (14, 116, 144))
        d = ImageDraw.Draw(img)
        for i in range(40):
            x = 120 + i * 16
            y1 = int(240 + 110 * math.sin(i * 0.35))
            y2 = int(240 - 110 * math.sin(i * 0.35))
            d.line([(x, y1), (x, y2)], fill=(125, 211, 252), width=3)
            d.ellipse([x - 8, y1 - 8, x + 8, y1 + 8], fill=(56, 189, 248))
            d.ellipse([x - 8, y2 - 8, x + 8, y2 + 8], fill=(34, 211, 238))
        d.text((48, 38), "Human Biology Mastery", fill=(255, 255, 255), font=_load_font(34, True))

    elif clean == "chemical_reactions":
        img = _gradient_bg(w, h, (236, 253, 245), (167, 243, 208))
        d = ImageDraw.Draw(img)
        for idx, (cx, col) in enumerate([(220, (16, 185, 129)), (400, (14, 165, 233)), (580, (245, 158, 11))]):
            d.polygon([(cx - 25, 120), (cx + 25, 120), (cx + 75, 360), (cx - 75, 360)], fill=(255, 255, 255), outline=(51, 65, 85))
            d.polygon([(cx - 48, 245), (cx + 48, 245), (cx + 70, 355), (cx - 70, 355)], fill=col)
            d.ellipse([cx - 10, 190 - idx * 15, cx + 10, 210 - idx * 15], fill=col)
        d.text((60, 40), "2H2 + O2 -> 2H2O", fill=(6, 78, 59), font=_load_font(32, True))

    elif clean == "earth_movements":
        img = _gradient_bg(w, h, (15, 23, 42), (30, 58, 138))
        d = ImageDraw.Draw(img)
        d.ellipse([230, 75, 570, 415], fill=(37, 99, 235), outline=(147, 197, 253), width=4)
        d.ellipse([290, 145, 420, 255], fill=(34, 197, 94))
        d.ellipse([435, 220, 535, 345], fill=(22, 163, 74))
        d.line([(295, 45), (505, 445)], fill=(250, 204, 21), width=4)
        d.text((48, 36), "Earth Rotation & 23.5 Tilt", fill=(255, 255, 255), font=_load_font(28, True))

    elif clean == "algebra_quadratic":
        img = _gradient_bg(w, h, (20, 46, 38), (15, 36, 30))
        d = ImageDraw.Draw(img)
        d.rectangle([28, 28, w - 28, h - 28], outline=(180, 130, 70), width=10)
        d.text((90, 135), "x^2 + 2x - 3 = 0", fill=(248, 250, 252), font=_load_font(54, True))
        d.text((90, 225), "(x + 3)(x - 1) = 0   =>   x = -3, 1", fill=(167, 243, 208), font=_load_font(30, False))

    elif clean == "essay_books":
        img = _gradient_bg(w, h, (248, 250, 252), (226, 232, 240))
        d = ImageDraw.Draw(img)
        palette = [(37, 99, 235), (220, 38, 38), (5, 150, 105), (217, 119, 6), (124, 58, 237)]
        for i, c in enumerate(palette):
            x = 140 + i * 105
            d.rounded_rectangle([x, 90 + (i % 2) * 25, x + 82, 410], radius=10, fill=c, outline=(15, 23, 42), width=3)
        d.text((135, 36), "Academic Writing & Rhetoric", fill=(15, 23, 42), font=_load_font(30, True))

    elif clean == "force_motion":
        img = _gradient_bg(w, h, (15, 23, 42), (76, 29, 149))
        d = ImageDraw.Draw(img)
        d.ellipse([210, 90, 590, 390], outline=(56, 189, 248), width=4)
        d.ellipse([260, 140, 540, 340], outline=(244, 114, 182), width=4)
        d.ellipse([365, 205, 435, 275], fill=(250, 204, 21))
        d.text((52, 36), "F = m x a  |  Force & Motion", fill=(255, 255, 255), font=_load_font(30, True))

    elif clean == "python_code":
        img = _gradient_bg(w, h, (15, 23, 42), (30, 41, 59))
        d = ImageDraw.Draw(img)
        d.rounded_rectangle([90, 75, 710, 405], radius=20, fill=(30, 41, 59), outline=(56, 189, 248), width=4)
        d.text((130, 115), "def solve_lms(n):", fill=(56, 189, 248), font=_load_font(30, True))
        d.text((155, 175), "for i in range(1, n + 1):", fill=(167, 243, 208), font=_load_font(26, False))
        d.text((185, 230), "print(f'Mastery Step {i}')", fill=(253, 224, 71), font=_load_font(26, False))

    else:  # photosynthesis_leaf & fallback
        img = _gradient_bg(w, h, (20, 83, 45), (5, 150, 105))
        d = ImageDraw.Draw(img)
        d.ellipse([180, 100, 620, 360], fill=(34, 197, 94), outline=(187, 247, 208), width=5)
        d.line([(180, 230), (620, 230)], fill=(220, 252, 231), width=6)
        d.text((64, 38), "6CO2 + 6H2O -> C6H12O6 + 6O2", fill=(255, 255, 255), font=_load_font(28, True))

    buf = io.BytesIO()
    img.save(buf, format="PNG")
    return buf.getvalue()


@lru_cache(maxsize=16)
def generate_lms_pdf_bytes(slug: str) -> bytes:
    """Generate rich printable PDF study notes & worksheets via ReportLab."""
    clean = slug.replace(".pdf", "").lower().strip()
    buf = io.BytesIO()
    doc = SimpleDocTemplate(buf, pagesize=A4, title=f"EduSHAMIIT LMS - {clean}")
    styles = getSampleStyleSheet()
    title_style = ParagraphStyle("LmsTitle", parent=styles["Title"], textColor=colors.HexColor("#1D4ED8"), fontSize=20)
    h2_style = ParagraphStyle("LmsH2", parent=styles["Heading2"], textColor=colors.HexColor("#0F172A"), spaceBefore=12)
    body_style = ParagraphStyle("LmsBody", parent=styles["BodyText"], fontSize=11, leading=16)

    story = [
        Paragraph("EduSHAMIIT Enterprise LMS — Study Resource", styles["Normal"]),
        Spacer(1, 8),
    ]

    if "algebra" in clean:
        story.append(Paragraph("Algebra Fundamentals — Quadratic Formula & Roots Cheat Sheet", title_style))
        story.append(Spacer(1, 10))
        story.append(Paragraph("Standard Quadratic Form: ax^2 + bx + c = 0 (where a != 0)", h2_style))
        story.append(Paragraph("• Sum of Roots = -b / a   |   Product of Roots = c / a", body_style))
        story.append(Paragraph("• Discriminant D = b^2 - 4ac determines nature of real/complex roots.", body_style))
    elif "biology" in clean or "homeostasis" in clean:
        story.append(Paragraph("Human Biology Mastery — Homeostasis & Organ Coordination", title_style))
        story.append(Spacer(1, 10))
        story.append(Paragraph("Cellular Organization & Feedback Regulation", h2_style))
        story.append(Paragraph("Cells combine into specialized tissues, organs, and tightly regulated physiological systems.", body_style))
    elif "worksheet" in clean:
        story.append(Paragraph("Human Respiratory System — Practice Worksheet", title_style))
        story.append(Spacer(1, 10))
        data = [
            ["Q#", "Question", "Topic"],
            ["1", "List all organs in air-flow sequence from nose to alveoli.", "Anatomy"],
            ["2", "Why does the trachea stay open even when pressure drops?", "Trachea"],
            ["3", "Contrast inhalation vs exhalation diaphragm shape.", "Mechanics"],
            ["4", "Explain oxygen binding with hemoglobin inside RBCs.", "Gas Transport"],
        ]
        tbl = Table(data, colWidths=[35, 330, 100])
        tbl.setStyle(TableStyle([
            ("BACKGROUND", (0, 0), (-1, 0), colors.HexColor("#2563EB")),
            ("TEXTCOLOR", (0, 0), (-1, 0), colors.white),
            ("GRID", (0, 0), (-1, -1), 0.5, colors.HexColor("#CBD5E1")),
            ("PADDING", (0, 0), (-1, -1), 6),
        ]))
        story.append(tbl)
    else:
        story.append(Paragraph("Human Respiratory System — Complete Study Notes", title_style))
        story.append(Spacer(1, 10))
        story.append(Paragraph("1. Major Respiratory Organs", h2_style))
        story.append(Paragraph(
            "Nose -> Pharynx -> Larynx -> Trachea (C-rings) -> Bronchi -> Bronchioles -> Alveoli -> Diaphragm.",
            body_style,
        ))
        story.append(Paragraph("2. Gas Exchange & Diaphragm Mechanics", h2_style))
        story.append(Paragraph(
            "During inhalation, the diaphragm flattens downward and external intercostal muscles expand the thoracic cavity, "
            "drawing air into ~300 million thin-walled alveoli for rapid O2/CO2 diffusion.",
            body_style,
        ))

    doc.build(story)
    return buf.getvalue()


@lru_cache(maxsize=8)
def generate_lms_audio_wav(slug: str) -> bytes:
    """Generate a clean pleasant ambient study audio WAV track (12 seconds) for inline Audio playback testing."""
    buf = io.BytesIO()
    sample_rate = 16000
    duration_sec = 12
    n_samples = sample_rate * duration_sec
    notes = [261.63, 293.66, 329.63, 392.00, 440.00, 392.00]
    with wave.open(buf, "wb") as wf:
        wf.setnchannels(1)
        wf.setsampwidth(2)
        wf.setframerate(sample_rate)
        frames = bytearray()
        for i in range(n_samples):
            t = i / sample_rate
            freq = notes[int(t / 2) % len(notes)]
            env = 0.25 * math.sin(math.pi * ((t % 2) / 2))
            val = int(32767 * env * math.sin(2 * math.pi * freq * t))
            frames.extend(struct.pack("<h", val))
        wf.writeframes(bytes(frames))
    return buf.getvalue()
