import ghidra.app.script.GhidraScript;
import ghidra.program.model.listing.Instruction;
import ghidra.program.model.listing.InstructionIterator;
import java.io.BufferedWriter;
import java.io.FileWriter;
import java.io.PrintWriter;

public class ExportInstructions extends GhidraScript {
  @Override
  public void run() throws Exception {
    try (PrintWriter w = new PrintWriter(new BufferedWriter(new FileWriter(getScriptArgs()[0])))) {
      InstructionIterator it = currentProgram.getListing().getInstructions(true);
      while (it.hasNext()) {
        Instruction i = it.next();
        w.println(String.format("%08X", i.getAddress().getOffset()));
      }
    }
  }
}
