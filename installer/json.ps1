# Keep comments and whitespace outside the entrypoints object on Windows PowerShell 5.1.
function Initialize-WingJson {
  if('Wing.Json' -as [type]){return}
  Add-Type -AssemblyName System.Web.Extensions
  Add-Type -ReferencedAssemblies System.Web.Extensions -TypeDefinition @'
using System;
using System.Collections;
using System.Collections.Generic;
using System.Text;
using System.Text.RegularExpressions;
using System.Web.Script.Serialization;
namespace Wing {
 public static class Json {
  static Regex token=new Regex(@"""(?:\\.|[^""\\])*""|//[^\r\n]*|/\*[\s\S]*?\*/|[{}\[\]:,]|[^""/\[\]\s{}:,]+");
  static string Clean(string text){
   var b=new StringBuilder();
   bool comma=false;
   foreach(Match m in token.Matches(text)){
    var value=m.Value;
    if(value.StartsWith("/"))continue;
    if(comma && value!="}" && value!="]")b.Append(',');
    comma=value==",";
    if(!comma)b.Append(value);
   }
   if(comma)throw new FormatException("Trailing JSON");
   return b.ToString();
  }
  static object Map(object value){
   var dict=value as IDictionary<string,object>;
   if(dict!=null){var ht=new System.Collections.Specialized.OrderedDictionary(StringComparer.Ordinal);foreach(var p in dict)ht.Add(p.Key,Map(p.Value));return ht;}
   var arr=value as object[];
   if(arr!=null){for(int i=0;i<arr.Length;i++)arr[i]=Map(arr[i]);}
   return value;
  }
  public static object Read(string text){return Map(new JavaScriptSerializer(){MaxJsonLength=16777216}.DeserializeObject(Clean(text)));}
  public static string Section(string text){
   var tokens=new List<Match>();foreach(Match m in token.Matches(text))if(!m.Value.StartsWith("/"))tokens.Add(m);
   if(tokens.Count<2 || tokens[0].Value!="{")throw new FormatException("Vicinae root");
   int start=0;
   foreach(var key in new[]{"providers","applications","entrypoints"}){
    int depth=0,child=-1;
    for(int i=start;i<tokens.Count;i++){
      var t=tokens[i].Value;
      if(t=="{"||t=="[")depth++;
      else if(t=="}"||t=="]"){if(--depth==0)break;}
      else if(depth==1 && t=="\""+key+"\"" && i+2<tokens.Count && tokens[i+1].Value==":"){
        if(child>=0 || tokens[i+2].Value!="{")throw new FormatException("Unexpected Vicinae section");
        child=i+2;
      }
    }
    if(child<0)break;
    start=child;
   }
   int level=0;
   for(int i=start;i<tokens.Count;i++){
     if(tokens[i].Value=="{")level++;
     if(tokens[i].Value=="}" && --level==0)return text.Substring(tokens[start].Index,tokens[i].Index+1-tokens[start].Index);
   }
   throw new FormatException("Invalid Vicinae object");
  }
 }
}
'@
}
function ConvertFrom-WingJson {
  param([Parameter(ValueFromPipeline)] [string] $InputObject)
  process {
    if($PSVersionTable.PSVersion.Major -gt 5){
      if($PSVersionTable.PSVersion -ge [version]'7.5'){return ($InputObject|ConvertFrom-Json -AsHashtable -DateKind String)}
      return ($InputObject|ConvertFrom-Json -AsHashtable)
    }
    Initialize-WingJson
    [Wing.Json]::Read($InputObject)
  }
}
