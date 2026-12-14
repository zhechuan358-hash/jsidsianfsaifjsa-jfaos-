"""Local document conversion. No uploads, network requests or changes to originals."""
import argparse
from collections import Counter
from datetime import date, datetime
import json
import logging
import os
from pathlib import Path
import re
import subprocess
import signal
import sys
import tempfile
import unicodedata
import zipfile
from xml.etree import ElementTree as ET

import fitz
from docx import Document
from openpyxl import Workbook, load_workbook
from openpyxl.styles import Alignment, Border, Font, PatternFill, Side
from openpyxl.utils import get_column_letter


class ConversionError(Exception):
    pass


active_process = None


def stop(signum, frame):
    if active_process is not None and active_process.poll() is None:
        os.killpg(active_process.pid, signal.SIGTERM)
        active_process.wait(timeout=5)
    raise SystemExit(130)


signal.signal(signal.SIGTERM, stop)


def normalized(text):
    return "".join(c for c in unicodedata.normalize("NFC", text) if not c.isspace())


def require_text(expected, actual):
    missing = Counter(normalized(expected)) - Counter(normalized(actual))
    if missing:
        raise ConversionError("文字完整性校验失败，未发布输出")


def pdf_document(path, editable=False):
    doc = fitz.open(path)
    if doc.needs_pass or not 1 <= len(doc) <= 100:
        doc.close()
        raise ConversionError("PDF 加密、损坏或超过 100 页")
    for page in doc:
        if editable and (page.widgets() and any(page.widgets())):
            doc.close()
            raise ConversionError("PDF 包含表单，暂不转换以避免丢失数据")
        if editable and any(page.annots() or []):
            doc.close()
            raise ConversionError("PDF 包含批注，请先合并批注后转换")
        text = page.get_text()
        if editable and page.get_images() and not text.strip():
            doc.close()
            raise ConversionError("包含扫描页或纯图片页，需要 OCR 校对后才能转 Word / Excel")
        if "\ufffd" in text or "\x00" in text:
            doc.close()
            raise ConversionError("PDF 字体编码无法可靠提取，请先处理文字识别")
    return doc


def docx_text(path):
    with zipfile.ZipFile(path) as archive:
        if archive.testzip():
            raise ConversionError("Word 文档包损坏")
        root = ET.fromstring(archive.read("word/document.xml"))
    ns = {"w": "http://schemas.openxmlformats.org/wordprocessingml/2006/main"}
    if root.findall(".//w:del", ns) or root.findall(".//w:ins", ns):
        raise ConversionError("Word 含未接受的修订，请先确认修订")
    return "".join(node.text or "" for node in root.findall(".//w:t", ns))


def office_binary():
    candidates = [Path.home()/"Applications/LibreOffice.app/Contents/MacOS/soffice",
                  Path("/Applications/LibreOffice.app/Contents/MacOS/soffice")]
    for path in candidates:
        if path.is_file():
            return str(path)
    raise ConversionError("需要安装 LibreOffice 才能保持 Office 文档排版并导出 PDF")


def office_export(source, fmt, directory):
    global active_process
    directory.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="flowcloud-office-profile-") as profile:
        Path(profile,"user").mkdir()
        Path(profile,"user","registrymodifications.xcu").write_text('<oor:items xmlns:oor="http://openoffice.org/2001/registry"><item oor:path="/org.openoffice.Office.Common/Security/Scripting"><prop oor:name="MacroSecurityLevel" oor:op="fuse"><value>3</value></prop></item></oor:items>',encoding="utf-8")
        command = [office_binary(), "-env:UserInstallation="+Path(profile).as_uri(),
                   "--headless", "--nologo", "--nodefault", "--nofirststartwizard",
                   "--convert-to", fmt, "--outdir", str(directory), str(source)]
        active_process = subprocess.Popen(command, stdout=subprocess.PIPE, stderr=subprocess.PIPE, start_new_session=True)
        try:
            active_process.communicate(timeout=180)
            returncode = active_process.returncode
        except subprocess.TimeoutExpired:
            os.killpg(active_process.pid, signal.SIGTERM)
            active_process.communicate(timeout=5)
            raise ConversionError("Office 引擎转换超时")
        finally:
            active_process = None
    output = directory/(source.stem+"."+fmt.split(":")[0])
    if returncode or not output.is_file() or not output.stat().st_size:
        raise ConversionError("Office 引擎无法转换此文档，请检查加密、格式和字体")
    return output


def style_sheet(sheet):
    sheet.freeze_panes = "A2"
    sheet.sheet_view.showGridLines = False
    border = Border(bottom=Side(style="hair", color="D9DEE7"))
    for row in sheet:
        for cell in row:
            cell.font = Font(name="Arial", size=11, bold=cell.row == 1, color="202A37")
            cell.alignment = Alignment(vertical="top", wrap_text=True)
            cell.border = border
            cell.fill = PatternFill("solid", fgColor="EAF0F7" if cell.row == 1 else "F7F9FC" if cell.row % 2 else "FFFFFF")
    for column in sheet.columns:
        letter = get_column_letter(column[0].column)
        sheet.column_dimensions[letter].width = min(48, max(16, max(len(str(c.value or "")) for c in column)+3))


def set_text(cell, value):
    # Preserve leading zeros and strings starting with '='; never invent formulas.
    cell.value = "" if value is None else str(value)
    cell.data_type = "s"


def pdf_to_xlsx(source, output):
    book = Workbook()
    metadata = book.active
    metadata.title = "来源页码"
    metadata.append(["PDF 页码", "表格数量", "工作表", "说明"])
    records = []
    with pdf_document(source, editable=True) as pdf:
        for p, page in enumerate(pdf, 1):
            found = page.find_tables()
            names = []
            for t, table in enumerate(found.tables, 1):
                rows = table.extract()
                if not rows or not any(any(c for c in row) for row in rows):
                    continue
                name = "第%d页-表%d" % (p, t)
                sheet = book.create_sheet(name)
                extra = 1 if table.header.external else 0
                if extra:
                    for c, value in enumerate(table.header.names, 1):
                        set_text(sheet.cell(1, c), value)
                for r, row in enumerate(rows, 1+extra):
                    for c, value in enumerate(row, 1):
                        set_text(sheet.cell(r, c), value)
                # Reconstruct merged grid cells using the source cell rectangles.
                xs = sorted(set(round(x, 3) for cell in table.cells if cell for x in (cell[0], cell[2])))
                ys = sorted(set(round(y, 3) for cell in table.cells if cell for y in (cell[1], cell[3])))
                for cell in table.cells:
                    if cell is None:
                        continue
                    x0,y0,x1,y1 = [round(v, 3) for v in cell]
                    c0,c1 = xs.index(x0)+1,xs.index(x1)
                    r0,r1 = ys.index(y0)+1+extra,ys.index(y1)+extra
                    if r1>r0 or c1>c0:
                        sheet.merge_cells(start_row=r0,end_row=r1,start_column=c0,end_column=c1)
                style_sheet(sheet)
                records.append((name, rows, extra))
                names.append(name)
            metadata.append([p, len(names), "、".join(names), "仅提取表格，正文不转换" if names else "未识别到表格"])
        if not records:
            raise ConversionError("未识别到可还原的表格，无法可靠转为 Excel")
    style_sheet(metadata)
    book.save(output)
    result = load_workbook(output, data_only=False)
    for name, rows, extra in records:
        sheet = result[name]
        for r, row in enumerate(rows, 1+extra):
            for c, value in enumerate(row, 1):
                expected = str(value or "")
                actual = str(sheet.cell(r,c).value or "")
                if normalized(expected)!=normalized(actual):
                    raise ConversionError("表格单元格校验失败，未发布输出")
    return ["仅提取已识别的表格；正文未转入工作表，来源页码已保留。PDF 中的公式仅保留可见文字。"]


def pdf_to_docx(source, output):
    from pdf2docx import Converter
    with pdf_document(source, editable=True) as pdf:
        expected = "".join(p.get_text() for p in pdf)
        if not expected.strip():
            raise ConversionError("PDF 无可提取文字，需要 OCR 后校对")
    converter = Converter(str(source))
    try:
        converter.convert(str(output), multi_processing=False)
    finally:
        converter.close()
    actual=docx_text(output)
    if Counter(normalized(expected))!=Counter(normalized(actual)):
        raise ConversionError("Word 文字数量校验失败，未发布输出")
    document = Document(output)
    for relation in document.part.rels.values():
        if "image" in relation.reltype and not relation.is_external:
            pix = fitz.Pixmap(relation.target_part.blob)
            if not pix.width or not pix.height:
                raise ConversionError("Word 图片校验失败")
    return ["文字完整性已校验；PDF 的阅读顺序、复杂排版及分页仍需打开 Word 复核。"]


def docx_to_xlsx(source, output):
    document = Document(source)
    docx_text(source)
    if not document.tables:
        raise ConversionError("Word 中没有真实表格，无法可靠转为 Excel")
    book = Workbook()
    book.remove(book.active)
    expected = []
    for i, table in enumerate(document.tables, 1):
        sheet = book.create_sheet("表%d" % i)
        seen = {}
        for r, row in enumerate(table.rows, 1):
            for c, cell in enumerate(row.cells, 1):
                key = cell._tc
                if key not in seen:
                    seen[key] = [r,c,r,c,cell.text]
                else:
                    seen[key][2] = max(seen[key][2],r)
                    seen[key][3] = max(seen[key][3],c)
        for r,c,r1,c1,text in seen.values():
            set_text(sheet.cell(r,c),text)
            expected.append((sheet.title,r,c,text))
            if r1>r or c1>c:
                sheet.merge_cells(start_row=r,end_row=r1,start_column=c,end_column=c1)
        style_sheet(sheet)
    book.save(output)
    result = load_workbook(output)
    for name,r,c,text in expected:
        if str(result[name].cell(r,c).value or "")!=text:
            raise ConversionError("Word 表格数据校验失败")
    return ["仅转换 Word 中的真实表格；正文、图片和排版不进入 Excel。"]


def checked_workbook(source, work):
    if source.suffix.lower()==".xlsx" and load_workbook(source)._external_links:
        raise ConversionError("工作簿依赖外部链接，请先更新并移除外部依赖")
    recalculated = office_export(source,"xlsx",work/"recalculated")
    formulas = load_workbook(recalculated,data_only=False)
    values = load_workbook(recalculated,data_only=True)
    if formulas._external_links:
        raise ConversionError("工作簿依赖外部链接，请先更新并移除外部依赖")
    for sheet in values:
        for row in sheet:
            for cell in row:
                if cell.data_type == "e":
                    raise ConversionError("工作簿含公式错误 %s!%s" % (sheet.title,cell.coordinate))
                if formulas[sheet.title][cell.coordinate].data_type == "f" and cell.value is None:
                    raise ConversionError("公式未产生可校验结果")
    return recalculated,values


def value_text(value):
    if value is None:
        return ""
    if isinstance(value,(datetime,date)):
        return value.isoformat()
    return str(value)


def xlsx_to_docx(source, output, work):
    _,book = checked_workbook(source,work)
    document = Document()
    document.styles["Normal"].font.name = "Arial"
    document.styles["Normal"].font.size = __import__("docx").shared.Pt(10)
    expected=[]
    for sheet in book:
        if sheet.sheet_state != "visible":
            continue
        if sheet.max_row*sheet.max_column>10000:
            raise ConversionError("单张工作表超过 10000 个单元格，无法安全排版为 Word")
        document.add_heading(sheet.title,level=1)
        expected.append(sheet.title)
        table = document.add_table(rows=sheet.max_row,cols=sheet.max_column)
        table.style = "Table Grid"
        for row in sheet:
            for cell in row:
                text=value_text(cell.value)
                table.cell(cell.row-1,cell.column-1).text=text
                expected.append(text)
        for merged in sheet.merged_cells.ranges:
            table.cell(merged.min_row-1,merged.min_col-1).merge(table.cell(merged.max_row-1,merged.max_col-1))
    document.save(output)
    require_text("".join(expected),docx_text(output))
    return ["工作表转为 Word 表格；公式保留计算值，图表、条件格式和隐藏工作表不转换。"]


def office_to_pdf(source, output, work):
    if source.suffix.lower() in (".xlsx",".xls",".ods"):
        prepared,book = checked_workbook(source,work)
        expected="".join(str(c.value) for s in book if s.sheet_state=="visible" for row in s for c in row if c.data_type=="s" and c.value)
    else:
        prepared=source
        if source.suffix.lower()!=".docx":
            prepared=office_export(source,"docx",work/"normalized")
        expected=docx_text(prepared)
    pdf=office_export(prepared,"pdf",work/"pdf")
    with pdf_document(pdf) as document:
        actual="".join(p.get_text() for p in document)
        require_text(expected,actual)
        for page in document:
            if page.rect.width*page.rect.height>10_000_000:
                raise ConversionError("输出 PDF 页面尺寸异常")
            page.get_pixmap(matrix=fitz.Matrix(0.5,0.5))
    output.write_bytes(pdf.read_bytes())
    return ["沿用 Office 排版与打印设置；已校验文字和 PDF 页面，特殊字体、图表及分页建议复核。"]


def convert(source, target, output):
    suffix=source.suffix.lower()
    with tempfile.TemporaryDirectory(prefix="flowcloud-office-work-") as directory:
        work=Path(directory)
        if suffix==".pdf" and target=="docx":
            return pdf_to_docx(source,output)
        if suffix==".pdf" and target=="xlsx":
            return pdf_to_xlsx(source,output)
        if suffix in (".docx",".doc",".odt",".rtf"):
            if target=="pdf":
                return office_to_pdf(source,output,work)
            prepared=source if suffix==".docx" else office_export(source,"docx",work/"normalized")
            if target=="xlsx":
                return docx_to_xlsx(prepared,output)
            if target=="docx":
                output.write_bytes(prepared.read_bytes());docx_text(output)
                return ["已转换为现代 Word 格式，复杂排版建议复核。"]
        if suffix in (".xlsx",".xls",".ods"):
            if target=="pdf":
                return office_to_pdf(source,output,work)
            if target=="docx":
                return xlsx_to_docx(source,output,work)
        raise ConversionError("此文档不支持该输出格式")


def main():
    parser=argparse.ArgumentParser()
    parser.add_argument("--source",required=True)
    parser.add_argument("--target",required=True)
    parser.add_argument("--output",required=True)
    args=parser.parse_args()
    output=Path(args.output)
    try:
        logging.disable(logging.INFO)
        warnings=convert(Path(args.source),args.target,output)
        print(json.dumps({"ok":True,"warnings":warnings},ensure_ascii=False))
    except Exception as error:
        output.unlink(missing_ok=True)
        message=str(error) if isinstance(error,ConversionError) else "文档转换失败："+str(error)
        print(json.dumps({"ok":False,"message":message},ensure_ascii=False))
        sys.exit(1)


if __name__=="__main__":
    main()
