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
///  A help-chat reply is untrusted content — it comes from an AI provider — and
///  it is rendered as HTML into the page. The Markdown library in safe mode
///  escapes active elements (script/iframe/object), but it does NOT restrict
///  link targets: <c>[x](javascript:alert(1))</c> is valid CommonMark and comes
///  out as a live anchor; and it lets every other inline tag through with its
///  attributes. These tests cover the URL allowlist and the allowlist of
///  elements and attributes that the rendered fragment is rebuilt from, and
///  check that legitimate markup is left alone.
/// </summary>
unit Kitto.ChatHtmlTests;

interface

uses
  DUnitX.TestFramework;

type
  [TestFixture]
  TKXChatHtmlSecurityTests = class
  public
    /// <summary>A dangerous link or image target never reaches the fragment,
    /// while the link text and legitimate targets survive.</summary>
    [Test]
    procedure Markdown_BlocksDangerousLinkTargets;
    /// <summary>The allowlist: schemes accepted, schemes refused, and the
    /// normalization (entities, whitespace) that must happen before the check.</summary>
    [Test]
    procedure IsSafeUrl_Rules;
    /// <summary>Only the unsafe attribute is rewritten; everything else,
    /// including text with no attribute at all, is returned unchanged.</summary>
    [Test]
    procedure SanitizeUrls_RewritesOnlyUnsafe;
    /// <summary>Inline HTML in a reply never becomes live markup with event
    /// handlers: the tags a reply needs keep only their harmless attributes,
    /// every other tag is shown as text.</summary>
    [Test]
    procedure SanitizeHtml_AllowlistOfTagsAndAttributes;
    /// <summary>The same through the whole pipeline, with the inputs that used
    /// to run script in the page.</summary>
    [Test]
    procedure Markdown_InlineHtmlIsInert;
    /// <summary>No image is ever loaded from the address a reply names, and a
    /// pair of dollar signs is not sent to an equation service.</summary>
    [Test]
    procedure Markdown_NoRemoteRequests;
    /// <summary>Closing tags cannot close the bubble that holds the fragment.</summary>
    [Test]
    procedure SanitizeHtml_BalancesTags;
  end;

implementation

uses
  System.SysUtils, // TStringHelper (ToLower on a string variable)
  System.RegularExpressions,
  Kitto.Web.Handler.Chat;

procedure TKXChatHtmlSecurityTests.Markdown_BlocksDangerousLinkTargets;
var
  LHtml: string;
begin
  LHtml := KXChatMarkdownToSafeHtml('[click](javascript:alert(1))');
  Assert.DoesNotContain(LHtml.ToLower, 'javascript:');
  Assert.Contains(LHtml, 'href="#"');
  Assert.Contains(LHtml, '>click</a>', 'the link text survives');

  LHtml := KXChatMarkdownToSafeHtml('![x](data:text/html;base64,AAAA)');
  Assert.DoesNotContain(LHtml.ToLower, 'data:');

  LHtml := KXChatMarkdownToSafeHtml(
    '[ok](https://docs.example.com/a.html) and [rel](grid/export.html)');
  Assert.Contains(LHtml, 'href="https://docs.example.com/a.html"');
  Assert.Contains(LHtml, 'href="grid/export.html"');
end;

procedure TKXChatHtmlSecurityTests.IsSafeUrl_Rules;
begin
  Assert.IsTrue(KXChatIsSafeUrl('https://a.b/c'));
  Assert.IsTrue(KXChatIsSafeUrl('http://a.b'));
  Assert.IsTrue(KXChatIsSafeUrl('mailto:x@y.z'));
  Assert.IsTrue(KXChatIsSafeUrl('#top'));
  Assert.IsTrue(KXChatIsSafeUrl('/docs/a.html'));
  Assert.IsTrue(KXChatIsSafeUrl('grid/export.html'));
  Assert.IsTrue(KXChatIsSafeUrl('page.html?x=1:2'), 'a colon after the query start is not a scheme');
  Assert.IsTrue(KXChatIsSafeUrl(''));

  Assert.IsFalse(KXChatIsSafeUrl('javascript:alert(1)'));
  Assert.IsFalse(KXChatIsSafeUrl('JavaScript:alert(1)'));
  Assert.IsFalse(KXChatIsSafeUrl(' java'#9'script:alert(1)'), 'whitespace and control chars are stripped first');
  Assert.IsFalse(KXChatIsSafeUrl('java&#115;cript:alert(1)'), 'entities are decoded first');
  Assert.IsFalse(KXChatIsSafeUrl('data:text/html,<b>x</b>'));
  Assert.IsFalse(KXChatIsSafeUrl('vbscript:msgbox'));
  Assert.IsFalse(KXChatIsSafeUrl('file:///C:/x'));
end;

procedure TKXChatHtmlSecurityTests.SanitizeUrls_RewritesOnlyUnsafe;
begin
  Assert.AreEqual('<a href="#">x</a><a href="https://ok">y</a>',
    KXChatSanitizeUrls('<a href="javascript:x()">x</a><a href="https://ok">y</a>'));
  Assert.AreEqual('<img src="#" alt="i">',
    KXChatSanitizeUrls('<img src=''data:image/png;base64,AA'' alt="i">'));
  Assert.AreEqual('<a HREF="#">x</a>',
    KXChatSanitizeUrls('<a HREF="JAVASCRIPT:x">x</a>'), 'the attribute name is matched case-insensitively');
  Assert.AreEqual('plain text', KXChatSanitizeUrls('plain text'));
end;

procedure TKXChatHtmlSecurityTests.SanitizeHtml_AllowlistOfTagsAndAttributes;
var
  LHtml: string;
begin
  Assert.AreEqual('<p>a <strong>b</strong></p>', KXChatSanitizeHtml('<p>a <strong>b</strong></p>'));
  Assert.AreEqual('<p>x</p>', KXChatSanitizeHtml('<p onclick="x()" style="position:fixed" id=a>x</p>'));
  Assert.AreEqual('<td align="center">x</td>', KXChatSanitizeHtml('<td align="center">x</td>'));
  Assert.AreEqual('<pre><code class="language-pascal">x</code></pre>',
    KXChatSanitizeHtml('<pre><code class="language-pascal">x</code></pre>'));
  Assert.AreEqual('<a href="https://ok/a?b=1&amp;c=2" target="_blank" rel="noopener noreferrer" title="t">y</a>',
    KXChatSanitizeHtml('<a href="https://ok/a?b=1&amp;c=2" title="t" onmouseover="x()">y</a>'));
  Assert.AreEqual('<a href="#">y</a>', KXChatSanitizeHtml('<a href=javascript:alert(1)>y</a>'),
    'an unquoted value is read as a browser reads it');
  Assert.AreEqual('<a href="#">y</a>', KXChatSanitizeHtml('<a href="java&#115;cript:x">y</a>'));
  Assert.AreEqual('<a href="mailto:a@example.com">m</a>', KXChatSanitizeHtml('<a href="mailto:a@example.com">m</a>'),
    'an address of the system stays put');
  Assert.AreEqual('<br><hr>', KXChatSanitizeHtml('<br/><hr />'));
  Assert.AreEqual('<input type="checkbox" disabled checked>',
    KXChatSanitizeHtml('<input checked disabled type="checkbox">'));

  LHtml := KXChatSanitizeHtml('<svg onload="x()"><form action="/kx/logout"><button>go</button></form>');
  Assert.DoesNotContain(LHtml, '<svg');
  Assert.DoesNotContain(LHtml, '<form');
  Assert.DoesNotContain(LHtml, '<button');
  Assert.Contains(LHtml, '&lt;svg', 'what is not an element of a reply is shown as text');

  LHtml := KXChatSanitizeHtml('<input type="text" onfocus="x()" autofocus>');
  Assert.DoesNotContain(LHtml, '<input');
  Assert.AreEqual('a &lt; b &gt; c &lt;!-- d --&gt;', KXChatSanitizeHtml('a < b > c <!-- d -->'));
  Assert.AreEqual('&lt;p onclick="x()', KXChatSanitizeHtml('<p onclick="x()'),
    'a tag that never ends is text');
end;

procedure TKXChatHtmlSecurityTests.Markdown_InlineHtmlIsInert;

  procedure CheckInert(const AMarkdown: string);
  var
    LHtml: string;
  begin
    LHtml := KXChatMarkdownToSafeHtml(AMarkdown).ToLower;
    Assert.IsFalse(TRegEx.IsMatch(LHtml, '<[a-z][^>]*\bon[a-z]+\s*='), 'event handler in: ' + LHtml);
    Assert.DoesNotContain(LHtml, '<img', AMarkdown);
    Assert.DoesNotContain(LHtml, 'javascript:', AMarkdown);
  end;

begin
  CheckInert('<img src=x onerror="alert(1)">');
  CheckInert('hello <img src=x onerror=alert(1)> world');
  CheckInert('```"><img src=x onerror=alert(1)>'#10'code'#10'```');
  CheckInert('<a href=javascript:alert(1)>click</a>');
  CheckInert('![x](https://a.b/x"onerror="alert(1))');
  CheckInert('<svg onload=alert(1)>');
  CheckInert('<details open ontoggle=alert(1)>x</details>');
  CheckInert('<p onmouseover=alert(1)>x</p>');
  CheckInert('<b'#9'onclick=alert(1)>x</b>');
  CheckInert('| a |'#10'|---|'#10'| <img src=x onerror=alert(1)> |');
end;

procedure TKXChatHtmlSecurityTests.Markdown_NoRemoteRequests;
var
  LHtml: string;
begin
  LHtml := KXChatMarkdownToSafeHtml('![the logo](https://third.party/p.png?d=SECRET)');
  Assert.DoesNotContain(LHtml, '<img');
  Assert.DoesNotContain(LHtml, 'src=');
  Assert.Contains(LHtml, '<a href="https://third.party/p.png?d=SECRET" target="_blank" rel="noopener noreferrer">the logo</a>',
    'a picture is offered as a link the user may follow');

  LHtml := KXChatMarkdownToSafeHtml('price US$10 and CAD$12 end');
  Assert.DoesNotContain(LHtml, 'codecogs');
  Assert.DoesNotContain(LHtml, '<img');
  Assert.Contains(LHtml, 'US$10 and CAD$12 end');
end;

procedure TKXChatHtmlSecurityTests.SanitizeHtml_BalancesTags;
begin
  Assert.AreEqual('x', KXChatSanitizeHtml('</div></div>x'));
  Assert.AreEqual('<div><p>x</p></div>', KXChatSanitizeHtml('<div><p>x</div>'));
  Assert.AreEqual('<ul><li>x</li></ul>', KXChatSanitizeHtml('<ul><li>x'));
end;

initialization
  TDUnitX.RegisterTestFixture(TKXChatHtmlSecurityTests);

end.
