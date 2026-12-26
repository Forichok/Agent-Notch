"""Check the Agent Notch desktop, including browser-only preferences and sample data."""
import argparse
from smoke import browser, evaluate


def run(script):
    # Exercise DOM controls without carrying data between documents or exposing app internals.
    assert evaluate("""(() => {
        const get=s=>document.querySelector(s), all=s=>Array.from(document.querySelectorAll(s));
        const check=(ok,message)=>{if(!ok) throw Error(message)};
        function click(s) { const e=get(s);check(e && e.getClientRects().length, 'Unavailable: '+s);e.click(); }
        function change(s,v) {
            const e=get(s);
            e.value=v;
            for (const type of ['input','change']) e.dispatchEvent(new Event(type,{bubbles:true}));
        }
        const scenario=name=>change('#scenario',name);
        const section=id=>click('[data-section='+id+']');
        const skin=id=>click('[data-choice='+id+']');
        const panel=get('#panel'), stage=get('.screen');
    """ + script + "\nreturn true})()")


def check(url, locale):
    browser("set", "viewport", 1360, 900)
    browser("open", url + locale + "?demo=settings#demo")
    browser("wait", "#pref-title")
    run("""
        check(all('[data-section]').length===9,'Missing preferences');
        check(all('.pref-grid button').length===23,'Theme picker');
        check(!get('#nd-house iframe'),'Unrequested wallpaper');
        for (const button of all('.pref-grid button')) {
            const id=button.dataset.choice;
            skin(id);
            check(panel.dataset.skin===id && get('#themes-list [aria-pressed=true]').dataset.theme===id,id);
        }
        skin('paper');
        click('[data-value=notch]'); skin('sakura');
        check(!get('#peek').hidden && get('#peek').dataset.skin==='sakura','Notch preview');
        click('[data-value=widget]'); skin('terminal');
        change('#pref-widgetSize','large');
        click('[data-do=viewWidget]');
        check(panel.hidden && get('#nd-widget').dataset.skin==='terminal' && get('#nd-widget .nd-piers'),'Widget');
        click('#notch');
        check(!panel.hidden && panel.dataset.skin==='paper','Independent surfaces');
        click('#nd-gear');
        change('#nd-find','Codex');
        check(get('[data-section=connection]'),'Search connections');
        change('#nd-find',document.documentElement.lang==='ru'?'компактный':'compact');
        check(get('[data-pref=compact]') && !get('.pref-scroll').hidden,'Search setting names');
        change('#nd-find',document.documentElement.lang==='ru'?'показать виджет':'show widget');
        check(get('[data-pref=widgetOn]') && !get('.pref-scroll').hidden,'Widget search');
        change('#nd-find','xxx-no-matches');
        check(get('.pref-scroll').hidden,'Search misses');
        click('[data-do=clear]');
        section('connection');
        click('[data-pref=hookClaude]');
        click('[data-test=Claude]');
        check(!get('#allow') && get('#nd-tip').textContent,'Disconnected');
        click('[data-pref=hookClaude]');
        section('sounds');change('#pref-requestTone','off');
        check(get('[data-listen=requestTone]').disabled,'Silent tone');
        section('list');click('[data-pref=group]');
        check(!get('.nd-group'),'Flat list');
        change('#pref-tree','hidden');
        check(!get('.nd-child'),'Subagent preference');
        section('limits');change('#pref-period','week');
        check(!get('.nd-budget'),'Threshold');
        change('[data-pref=threshold]',60);
        check(get('.nd-budget').innerText.includes('54%'),'Weekly budget');
        section('requests');click('[data-pref=answer]'); click('[data-do=request]');
        check(!get('#allow') && get('.nd-handback'),'Handback');
        click('[data-act=reconnect]');
        check(get('#allow'),'Answered from the notch');
    """)
    browser("reload")
    browser("wait", "#pref-title")
    run("""
        check(panel.dataset.skin==='paper' && get('#nd-widget').dataset.skin==='terminal','Preference persistence');
        check(get('#themes-list [aria-pressed=true]').dataset.theme==='paper','Restored gallery');
        section('vault');click('[data-lib=new]');
        change('#pref-vault input','<i>local test</i>');change('#pref-vault textarea','Hello <b>world</b>');
        click('form .lib-primary');
        check(get('.lib-sample p').textContent==='Hello <b>world</b>' && !get('.lib-sample p b'),'Prompt text');
        click('[data-lib=remove]'); click('[data-lib=remove]');
        check(all('.lib-row').length===3,'Remove prompt');
        click('[data-key=skills]');check(get('.lib-sample p').textContent==='$review','Skills');
        click('[data-key=stats]');check(all('.lib-stat').length===3,'Statistics');
        section('general');click('[data-pref=compact]');
        check(stage.classList.contains('nd-compact'),'Compact list');
        click('[data-do=reset]');click('[data-do=reset]');
        check(get('#nd-widget').hidden && panel.dataset.skin==='pixel' && get('.nd-child'),'Reset');
        click('[data-act=filter][data-id=working]');
        check(all('#nd-rows [data-act=agent]').length===2 && !get('#allow'),'Working filter');
        click('[data-act=filter][data-id=all]');
        click('[data-act=project][data-id=Tidepool]');
        check(!get('#allow') && get('.nd-row').dataset.id==='glm','Project filter');
        click('.nd-clear');click('[data-act=search]');change('#nd-query','no-such-session');
        check(get('.nd-empty') && !get('#allow'),'Empty results');
        change('#nd-query','TileCache.swift');
        check(all('#nd-rows [data-act=agent]').length===1 && get('.nd-row').dataset.id==='codex','Search session');
        get('#nd-query').dispatchEvent(new KeyboardEvent('keydown',{key:'Enter',bubbles:true}));
        check(get('.ndd-location').textContent.includes('offline-maps'),'Open the matched agent');
        check(all('[data-page]').length===6,'Agent card tabs');
        for (const tab of all('[data-page]')) {
            tab.click();check(tab.ariaPressed==='true' && get('.nd-desk .ndd-stack').innerText.length,tab.dataset.page);
        }
        click('[data-act=close]');click('[data-act=history]');
        for (const tab of all('[data-page]')) {
            tab.click();check(tab.ariaPressed==='true' && get('.nd-desk .ndd-stack').innerText.length,tab.dataset.page);
        }
        check(get('.nd-desk [download]').href.endsWith('/media/day.gif'),'Day export');
        change('.nd-desk input[type=range]',96);
        click('[data-act=close]');scenario('question');
        click('[data-act=route]');check(stage.dataset.step==='run','Question');
        scenario('plan');check(all('.nd-ticket li').length===2,'Plan');click('#deny');
        check(stage.dataset.step==='deny','Decline plan');
        scenario('issue');click('[data-act=log]');
        check(get('[data-page=log]').ariaPressed==='true' && get('#nd-detail').innerText.includes('TS2322'),'Error log');
        click('[data-act=close]');click('[data-act=retry]');check(stage.dataset.step==='run','Retry');
        scenario('busy');check(get('[data-act=filter][data-id=all] b').innerText==='9','Busy day');
        scenario('auto');check(get('.nd-auto') && !get('#allow') && !get('#deny'),'Auto review');click('[data-act=history]');
    """)
    browser("wait", ".screen[data-step=done]")
    run("""
        check(get('.nd-body').innerText.includes(document.documentElement.lang==='ru'?'Тесты прошли':'Tests passed'),'Live recap');
        click('[data-act=close]');
    """)
    before = evaluate("scrollY")
    browser("click", "#expand")
    browser("click", "#settings")
    browser("click", "[data-section=house]")
    browser("click", "[data-do=atlas]")
    browser("wait", "#nd-house iframe")
    run("""
        check(get('#nd-full').open && get('#nd-house iframe').sandbox.value==='allow-scripts','Isolated house');
        check(panel.hidden && !get('#nd-house-tools').hidden,'Explore house');
    """)
    browser("click", "#expand")
    browser("wait", "--fn", "document.querySelector('#nd-stage').parentElement.id==='demo'")
    assert abs(evaluate("scrollY") - before) <= 1
    browser("click", "#settings")
    run("check(!get('#nd-settings').hidden && get('[data-pref=house]').checked, 'House preference');")
    browser("wait", "--fn", "document.querySelector('#nd-settings').getAnimations().length===0")
    browser("click", "[data-pref=house]")
    for width in [320, 390, 768, 1024, 1440]:
        browser("set", "viewport", width, 850)
        run("""
            check(!get('#nd-house iframe'),'House unloaded');
            const drawer=get('#nd-settings');
            for (const id of ['appearance','list','sounds','requests','limits','vault','house','connection','general']) {
                if (innerWidth<=680) change('#pref-jump',id);
                else section(id);
                const content=get('.pref-scroll');
                check(content.scrollWidth<=content.clientWidth+1 && drawer.scrollWidth<=drawer.clientWidth+1 &&
                    !content.hidden && get('[data-section='+id+']').ariaPressed==='true',innerWidth+' '+id);
            }
            check(panel.hidden===(innerWidth<=990),'Side-by-side breakpoint');
            if (innerWidth===390) {
                change('#pref-jump','list');
                change('[data-pref=maxMarks]',10);
                scenario('busy');
                const wing=get('.wing');
                check(wing.getBoundingClientRect().left>=stage.getBoundingClientRect().left &&
                      !wing.querySelector('.pixel'),'Fit marks to the menu bar');
                click('#settings');
            }
        """)
    run("""
        click('[data-do=reset]');click('[data-do=reset]');
        check(!get('#nd-full').open && panel.dataset.skin==='pixel','Final reset');
    """)
    errors = browser("errors")
    assert not errors, errors
    print(f'{locale or "en/"} 9 sections, 23 skins, 3 surfaces, 6 scenarios, library, cards, house and 5 layouts passed', flush=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("url")
    home = parser.parse_args().url.rstrip("/") + "/"
    try:
        for translation in ["", "ru/"]:
            check(home, translation)
    finally:
        browser("close")
