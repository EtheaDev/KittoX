program KittoXTests;

{$APPTYPE CONSOLE}
{$STRONGLINKTYPES ON}

uses
  System.SysUtils,
  DUnitX.Loggers.Console,
  DUnitX.Loggers.Xml.NUnit,
  DUnitX.TestFramework,
  // Registers the FireDAC adapter, which the integration tests ask for by id...
  EF.DB.FD,
  // ADO is COM, so Windows only: on Linux the ADO test cases find no adapter.
  {$IFDEF MSWINDOWS}
  EF.DB.ADO,
  {$ENDIF}
  // ...and the physical drivers it dispatches to. Without these the DriverID of
  // a connection resolves to nothing and FireDAC reports a missing object
  // factory, so every integration test would be skipped for the wrong reason.
  FireDAC.Stan.Def,
  FireDAC.Stan.Async,
  FireDAC.DApt,
  FireDAC.Phys.ODBCBase,
  FireDAC.Phys.MSSQL,
  FireDAC.Phys.MSSQLDef,
  FireDAC.Phys.FB,
  FireDAC.Phys.FBDef,
  FireDAC.Phys.PG,
  FireDAC.Phys.PGDef,
  FireDAC.Phys.Oracle,
  FireDAC.Phys.OracleDef,
  Kitto.TestUtils in '..\..\Source\Kitto.TestUtils.pas',
  EF.StrUtilsTests in '..\..\Source\EF.StrUtilsTests.pas',
  EF.MacrosTests in '..\..\Source\EF.MacrosTests.pas',
  EF.RegExTests in '..\..\Source\EF.RegExTests.pas',
  EF.TreeTests in '..\..\Source\EF.TreeTests.pas',
  EF.SQLJSONTests in '..\..\Source\EF.SQLJSONTests.pas',
  EF.YAMLTests in '..\..\Source\EF.YAMLTests.pas',
  EF.XMLTests in '..\..\Source\EF.XMLTests.pas',
  EF.StreamsTests in '..\..\Source\EF.StreamsTests.pas',
  Kitto.MetadataCatalogTests in '..\..\Source\Kitto.MetadataCatalogTests.pas',
  Kitto.MasterDetailTests in '..\..\Source\Kitto.MasterDetailTests.pas',
  Kitto.InsertCommandTests in '..\..\Source\Kitto.InsertCommandTests.pas',
  Kitto.FormRegionsTests in '..\..\Source\Kitto.FormRegionsTests.pas',
  Kitto.YamlNodeDeclarationTests in '..\..\Source\Kitto.YamlNodeDeclarationTests.pas',
  EF.DBTests in '..\..\Source\EF.DBTests.pas',
  Kitto.TestDB in '..\..\Source\Kitto.TestDB.pas',
  EF.DBIntegrationTests in '..\..\Source\EF.DBIntegrationTests.pas',
  EF.LoggerTests in '..\..\Source\EF.LoggerTests.pas',
  EF.SysTests in '..\..\Source\EF.SysTests.pas',
  Kitto.JWTTests in '..\..\Source\Kitto.JWTTests.pas',
  Kitto.WebRoutesTests in '..\..\Source\Kitto.WebRoutesTests.pas',
  Kitto.AuthTests in '..\..\Source\Kitto.AuthTests.pas',
  Kitto.SessionTests in '..\..\Source\Kitto.SessionTests.pas',
  Kitto.TwoFactorTests in '..\..\Source\Kitto.TwoFactorTests.pas',
  EF.ValidationTests in '..\..\Source\EF.ValidationTests.pas',
  EF.SecretsTests in '..\..\Source\EF.SecretsTests.pas',
  Kitto.UserFormatsTests in '..\..\Source\Kitto.UserFormatsTests.pas',
  Kitto.FieldRulesTests in '..\..\Source\Kitto.FieldRulesTests.pas',
  Kitto.DBUtilsTests in '..\..\Source\Kitto.DBUtilsTests.pas',
  Kitto.ChatHtmlTests in '..\..\Source\Kitto.ChatHtmlTests.pas',
  Kitto.ChatStoreTests in '..\..\Source\Kitto.ChatStoreTests.pas',
  Kitto.ChatSearchTests in '..\..\Source\Kitto.ChatSearchTests.pas',
  Kitto.ChatPromptTests in '..\..\Source\Kitto.ChatPromptTests.pas',
  Kitto.ChatSchemaTests in '..\..\Source\Kitto.ChatSchemaTests.pas',
  Kitto.ChatAppRequestTests in '..\..\Source\Kitto.ChatAppRequestTests.pas',
  Kitto.ChatUsageTests in '..\..\Source\Kitto.ChatUsageTests.pas',
  Kitto.ChatAskForDataTests in '..\..\Source\Kitto.ChatAskForDataTests.pas',
  Kitto.DBMigrationsTests in '..\..\Source\Kitto.DBMigrationsTests.pas',
  Kitto.FiltersTests in '..\..\Source\Kitto.FiltersTests.pas',
  Kitto.SMSTests in '..\..\Source\Kitto.SMSTests.pas',
  Kitto.EmailReceiveTests in '..\..\Source\Kitto.EmailReceiveTests.pas',
  Kitto.OutboundMessagesTests in '..\..\Source\Kitto.OutboundMessagesTests.pas',
  Kitto.AuthDBTests in '..\..\Source\Kitto.AuthDBTests.pas',
  Kitto.ChatScreenTests in '..\..\Source\Kitto.ChatScreenTests.pas',
  Kitto.ChatHistoryTests in '..\..\Source\Kitto.ChatHistoryTests.pas',
  Kitto.ChatAttachmentTests in '..\..\Source\Kitto.ChatAttachmentTests.pas',
  Kitto.HttpSysTests in '..\..\Source\Kitto.HttpSysTests.pas',
  Kitto.VendoredPatchTests in '..\..\Source\Kitto.VendoredPatchTests.pas',
  Kitto.BcryptTests in '..\..\Source\Kitto.BcryptTests.pas',
  Kitto.PDFiumTests in '..\..\Source\Kitto.PDFiumTests.pas';

var
  LRunner: ITestRunner;
  LResults: IRunResults;
  LConsoleLogger: ITestLogger;
  LNUnitLogger: ITestLogger;

begin
  try
    TDUnitX.CheckCommandLine;
    LRunner := TDUnitX.CreateRunner;
    LRunner.UseRTTI := True;
    // A test that only checks "this returns at all" makes no Assert call of its
    // own; that is not a defect in the test.
    LRunner.FailsOnNoAsserts := False;

    if TDUnitX.Options.ConsoleMode <> TDunitXConsoleMode.Off then
    begin
      LConsoleLogger := TDUnitXConsoleLogger.Create(
        TDUnitX.Options.ConsoleMode = TDunitXConsoleMode.Quiet);
      LRunner.AddLogger(LConsoleLogger);
    end;
    // NUnit-shaped XML, for a CI server to pick up (-x:<file> to choose it).
    LNUnitLogger := TDUnitXXMLNUnitFileLogger.Create(TDUnitX.Options.XMLOutputFile);
    LRunner.AddLogger(LNUnitLogger);

    LResults := LRunner.Execute;
    if not LResults.AllPassed then
      System.ExitCode := EXIT_ERRORS;

    if TDUnitX.Options.ExitBehavior = TDUnitXExitBehavior.Pause then
    begin
      System.Write('Done.. press <Enter> key to quit.');
      System.Readln;
    end;
  except
    on E: Exception do
    begin
      System.Writeln(E.ClassName, ': ', E.Message);
      System.ExitCode := EXIT_ERRORS;
    end;
  end;
end.
