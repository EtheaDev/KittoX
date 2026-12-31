{-------------------------------------------------------------------------------
   Copyright 2012-2026 Ethea S.r.l.

   Licensed under the Apache License, Version 2.0 (the "License");
   you may not use this file except in compliance with the License.
   You may obtain a copy of the License at

       http://www.apache.org/licenses/LICENSE-2.0

   Unless required by applicable law or agreed to in writing, software
   distributed under the License is distributed on an "AS IS" BASIS,
   WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
   See the License for the specific language governing permissions and
   limitations under the License.
-------------------------------------------------------------------------------}

/// <summary>
///  The filters of a List built from the metadata: options from the
///  AllowedValues of a field, a number on several columns, a range of dates.
///  The view is KxScreenDollFilters of Test\Data\ChatScreenHome; nothing here
///  reads a database.
/// </summary>
unit Kitto.FiltersTests;

interface

uses
  DUnitX.TestFramework;

type
  [TestFixture]
  TKXFiltersTests = class
  public
    [Setup]
    procedure Setup;
    [TearDown]
    procedure TearDown;

    [Test]
    procedure List_OptionsFromTheAllowedValuesThenTheItems;
    [Test]
    procedure List_OnlyAnAllowedValueOrAnItemFilters;
    [Test]
    procedure ButtonList_TheValuesChosenJoinedWithOr;
    [Test]
    procedure NumericSearch_OnEveryFieldWithoutTheSign;
    [Test]
    procedure DateRangeSearch_TheLastDayIsWhole;
    [Test]
    procedure PostedValue_FromAndTo;
  end;

implementation

uses
  System.SysUtils,
  System.IOUtils,
  EF.Types,
  EF.Tree,
  Kitto.Config,
  Kitto.Metadata.Views,
  Kitto.Html.Filters,
  Kitto.TestUtils;

function ItemsOfTheView: TEFNode;
var
  LView: TKView;
begin
  LView := TKConfig.Instance.Views.FindView('KxScreenDollFilters');
  Assert.IsNotNull(LView, 'KxScreenDollFilters');
  Result := LView.FindNode('Controller/Filters/Items');
  Assert.IsNotNull(Result, 'Filters/Items');
end;

// The expression of the filter at AIndex alone, with AValue.
function ExpressionOf(const AItems: TEFNode; const AIndex: Integer; const AValue: string): string;
begin
  Result := BuildFilterExpression(AItems, 'and',
    function(I: Integer): string
    begin
      if I = AIndex then
        Result := AValue
      else
        Result := '';
    end);
end;

{ TKXFiltersTests }

procedure TKXFiltersTests.Setup;
begin
  TKConfig.AppHomePath := IncludeTrailingPathDelimiter(
    TPath.Combine(TKTestUtils.DataPath, 'ChatScreenHome'));
  TKConfig.DestroyInstance;
end;

procedure TKXFiltersTests.TearDown;
begin
  TKConfig.DestroyInstance;
end;

procedure TKXFiltersTests.List_OptionsFromTheAllowedValuesThenTheItems;
var
  LOptions: TEFPairs;
begin
  LOptions := KXFilterListOptions(ItemsOfTheView.Children[0]);
  Assert.AreEqual(3, Integer(Length(LOptions)));
  Assert.AreEqual('A', LOptions[0].Key);
  Assert.AreEqual('Active', LOptions[0].Value);
  Assert.AreEqual('S', LOptions[1].Key);
  Assert.AreEqual('Cheap', LOptions[2].Key, 'the item of the filter after the values');
end;

procedure TKXFiltersTests.List_OnlyAnAllowedValueOrAnItemFilters;
var
  LItems: TEFNode;
  LExpr: string;
begin
  LItems := ItemsOfTheView;
  LExpr := ExpressionOf(LItems, 0, 'S');
  Assert.Contains(LExpr, '= ''S''');
  Assert.Contains(UpperCase(LExpr), 'STATUS');
  Assert.AreEqual('(PRICE < 10)', ExpressionOf(LItems, 0, 'Cheap'), 'an item of its own');
  Assert.AreEqual('', ExpressionOf(LItems, 0, 'X''; drop table T; --'), 'not one of the values');
  Assert.AreEqual('', ExpressionOf(LItems, 0, ''), 'the first option filters nothing');
end;

procedure TKXFiltersTests.ButtonList_TheValuesChosenJoinedWithOr;
var
  LExpr: string;
begin
  LExpr := ExpressionOf(ItemsOfTheView, 1, 'A,S,Z');
  Assert.Contains(LExpr, '= ''A'')');
  Assert.Contains(LExpr, ' or (');
  Assert.Contains(LExpr, '= ''S'')');
  Assert.DoesNotContain(LExpr, '''Z''', 'not one of the values');
end;

procedure TKXFiltersTests.NumericSearch_OnEveryFieldWithoutTheSign;
var
  LItems: TEFNode;
  LExpr: string;
begin
  LItems := ItemsOfTheView;
  LExpr := ExpressionOf(LItems, 2, '-12,5');
  Assert.Contains(LowerCase(LExpr), 'abs(');
  Assert.Contains(LExpr, ' = 12.5 or abs(');
  Assert.Contains(UpperCase(LExpr), 'PRICE');
  Assert.Contains(UpperCase(LExpr), 'PIECES');
  Assert.AreEqual('(1 = 0)', ExpressionOf(LItems, 2, '12 or 1=1'), 'not a number: nothing');
end;

procedure TKXFiltersTests.DateRangeSearch_TheLastDayIsWhole;
var
  LItems: TEFNode;
begin
  // Outside a view: the column as written, the standard date literal.
  LItems := TEFNode.Create('Items');
  try
    LItems.AddChild('DateRangeSearch', 'Period').SetString('FieldName', 'D.DUE_DATE');
    Assert.AreEqual('(D.DUE_DATE >= DATE ''2026-01-01'' and D.DUE_DATE < DATE ''2026-02-01'')',
      ExpressionOf(LItems, 0, '2026-01-01..2026-01-31'));
    Assert.AreEqual('(D.DUE_DATE < DATE ''2027-01-01'')', ExpressionOf(LItems, 0, '..2026-12-31'), 'to only');
    Assert.AreEqual('(D.DUE_DATE >= DATE ''2026-03-01'')', ExpressionOf(LItems, 0, '2026-03-01..'), 'from only');
    Assert.AreEqual('', ExpressionOf(LItems, 0, '2026-02-30..x'), 'not dates');
  finally
    LItems.Free;
  end;
end;

procedure TKXFiltersTests.PostedValue_FromAndTo;
begin
  Assert.AreEqual('2026-01-01..', GetPostedFilterValue(3,
    function(AName: string): string
    begin
      if AName = 'f_3__from' then
        Result := '2026-01-01'
      else
        Result := '';
    end));
  Assert.AreEqual('', GetPostedFilterValue(3,
    function(AName: string): string
    begin
      Result := '';
    end), 'nothing posted');
end;

initialization
  TDUnitX.RegisterTestFixture(TKXFiltersTests);

end.
