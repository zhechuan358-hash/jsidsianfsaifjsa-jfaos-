"""End-to-end checks against real PDF, DOCX and XLSX files."""
from collections import Counter
import importlib.util
from pathlib import Path
import subprocess
import tempfile
import os
import zipfile

import fitz
from docx import Document
from openpyxl import Workbook, load_workbook

spec=importlib.util.spec_from_file_location("worker",Path(__file__).parents[1]/"OfficeConversion/worker.py")
worker=importlib.util.module_from_spec(spec)
spec.loader.exec_module(worker)


def main():
    with tempfile.TemporaryDirectory(prefix="flowcloud-office-tests-") as temporary:
        root=Path(temporary)
        pdf=root/"tables.pdf"
        document=fitz.open()
        page=document.new_page(width=595,height=842)
        page.insert_text((60,70),"Conversion accuracy sample",fontsize=18)
        page.insert_text((60,110),"Original values and leading zeros must remain unchanged.",fontsize=11)
        xs=[60,220,350,510]
        ys=[160,200,240,280]
        for x in xs: page.draw_line((x,ys[0]),(x,ys[-1]),color=(0,0,0),width=0.6)
        for y in ys: page.draw_line((xs[0],y),(xs[-1],y),color=(0,0,0),width=0.6)
        values=[["项目","数量","金额"],["相机","002","1,299.50"],["=SUM(A1:A2)","0","-15.00"]]
        for r,row in enumerate(values):
            for c,value in enumerate(row): page.insert_text((xs[c]+8,ys[r]+25),value,fontsize=10,fontname="china-s" if any(ord(ch)>127 for ch in value) else "helv")
        page2=document.new_page(width=595,height=842)
        page2.insert_text((60,70),"Page two without tables",fontsize=16)
        document.save(pdf);document.close()
        original=pdf.read_bytes()
        for target in ("docx","xlsx"):
            output=root/("pdf-output."+target)
            warnings=worker.convert(pdf,target,output)
            assert output.is_file() and warnings
            if target=="docx":
                assert Counter(worker.normalized(worker.docx_text(output)))==Counter(worker.normalized("".join(p.get_text() for p in fitz.open(pdf))))
                assert len(Document(output).tables)==1
            else:
                workbook=load_workbook(output,data_only=False)
                assert workbook["来源页码"]["B3"].value==0
                sheet=workbook["第1页-表1"]
                assert [[str(sheet.cell(r,c).value or "") for c in range(1,4)] for r in range(1,4)]==values
                assert sheet["B2"].value=="002" and sheet["A3"].data_type=="s"
            print("PDF ->",target.upper(),"text/table data and source page checks passed",flush=True)
        word=root/"document.docx"
        text=root/"document.txt"
        text.write_text("Original Word document\nA paragraph before the table.\n",encoding="utf-8")
        subprocess.run(["/usr/bin/textutil","-convert","docx","-output",str(word),str(text)],check=True)
        doc=Document(word)
        table=doc.add_table(rows=3,cols=3)
        for r,row in enumerate(values):
            for c,value in enumerate(row): table.cell(r,c).text=value
        doc.save(word)
        for target in ("pdf","xlsx"):
            output=root/("word-output."+target)
            worker.convert(word,target,output)
            if target=="xlsx":
                workbook=load_workbook(output)
                assert workbook["表1"]["B2"].value=="002"
                assert workbook["表1"]["A3"].data_type=="s"
            else:
                with fitz.open(output) as result: worker.require_text(worker.docx_text(word),"".join(p.get_text() for p in result))
            print("Word ->",target.upper(),"checks passed",flush=True)
        excel=root/"workbook.xlsx"
        book=Workbook();sheet=book.active;sheet.title="Budget"
        sheet.append(["Item","Amount"]);sheet.append(["Camera",1299.5]);sheet.append(["Lens",-15]);sheet.append(["Total","=SUM(B2:B3)"])
        sheet.column_dimensions["A"].width=22;sheet.column_dimensions["B"].width=18
        for row in range(2,5): sheet.cell(row,2).number_format='#,##0.00'
        sheet.print_options.horizontalCentered=True
        sheet.page_setup.orientation="portrait"
        second=book.create_sheet("第二张表");second.append(["编号","数值"]);second.append(["002",0])
        book.save(excel)
        for target in ("pdf","docx"):
            output=root/("excel-output."+target)
            worker.convert(excel,target,output)
            if target=="docx":
                result=Document(output)
                assert len(result.tables)==2
                assert "1284.5" in worker.docx_text(output)
                assert "002" in worker.docx_text(output)
            else:
                with fitz.open(output) as result:
                    assert len(result)>=2
                    assert "1,284.50" in "".join(p.get_text() for p in result)
            print("Excel ->",target.upper(),"formulas, worksheets and values checked",flush=True)
        assert pdf.read_bytes()==original
        scan=root/"scanned.pdf"
        doc=fitz.open();page=doc.new_page()
        pix=fitz.Pixmap(fitz.csRGB,(0,0,50,50));pix.clear_with(255)
        page.insert_image(fitz.Rect(10,10,200,200),pixmap=pix);doc.save(scan);doc.close()
        try: worker.convert(scan,"docx",root/"scan.docx");raise AssertionError("Scan accepted")
        except worker.ConversionError as error: assert "OCR" in str(error)
        plain=root/"no-table.pdf"
        doc=fitz.open();page=doc.new_page();page.insert_text((50,50),"No tables");doc.save(plain);doc.close()
        try: worker.convert(plain,"xlsx",root/"plain.xlsx");raise AssertionError("No-table accepted")
        except worker.ConversionError as error: assert "表格" in str(error)
        bad=root/"broken.pdf";bad.write_bytes(b"broken pdf")
        rejected=False
        try: worker.convert(bad,"docx",root/"bad.docx")
        except Exception: rejected=True
        assert rejected
        merged=root/"merged.pdf"
        doc=fitz.open();page=doc.new_page(width=595,height=842)
        for x in (60,350,510): page.draw_line((x,160),(x,280))
        page.draw_line((220,200),(220,280))
        for y in ys: page.draw_line((60,y),(510,y))
        page.insert_text((70,185),"Merged title");page.insert_text((360,185),"Value")
        for r,row in enumerate(values[1:],1):
            for c,value in enumerate(row): page.insert_text((xs[c]+8,ys[r]+25),value,fontname="china-s" if any(ord(ch)>127 for ch in value) else "helv",fontsize=10)
        doc.save(merged);doc.close()
        worker.convert(merged,"xlsx",root/"merged.xlsx")
        merged_result=load_workbook(root/"merged.xlsx")
        assert "A1:B1" in {str(r) for r in merged_result["第1页-表1"].merged_cells.ranges}
        faulty=root/"formula-error.xlsx"
        book=Workbook();book.active["A1"]="=1/0";book.save(faulty)
        try: worker.convert(faulty,"pdf",root/"faulty.pdf");raise AssertionError("Formula error accepted")
        except worker.ConversionError as error: assert "公式" in str(error)
        if os.environ.get("FLOWCLOUD_EXAMPLES"):
            mapping={"tables.pdf":"原始PDF.pdf","document.docx":"原始Word.docx","workbook.xlsx":"原始Excel.xlsx","pdf-output.docx":"PDF转Word.docx","pdf-output.xlsx":"PDF转Excel.xlsx","word-output.pdf":"Word转PDF.pdf","word-output.xlsx":"Word转Excel.xlsx","excel-output.pdf":"Excel转PDF.pdf","excel-output.docx":"Excel转Word.docx","merged.pdf":"原始合并表格.pdf","merged.xlsx":"合并表格转Excel.xlsx"}
            with zipfile.ZipFile(os.environ["FLOWCLOUD_EXAMPLES"],"w",zipfile.ZIP_DEFLATED) as archive:
                for file,name in mapping.items(): archive.write(root/file,name)
        print("Scanned/no-table/corrupt rejection and original-file preservation passed",flush=True)


if __name__=="__main__":main()
